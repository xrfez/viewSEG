## The map window: the survey's sources and receivers in survey
## coordinates, north up, always at equal aspect, with no basemap (nothing
## is fetched from anywhere). One layer per loaded survey file's sources and
## receivers (discs: the Preplot group), the open file's own positions
## (rings: the Recorded group) and the highlight on top (`view/maplayers`);
## each layer and each group can be hidden ("Layers" in the strip; a layer
## also from the right-click menu of one of its points).
##
## The window reads `core` and issues `Command`s; it never changes the
## state itself. ImPlot only frames the plot (its axes show no values: the
## scale bar, the north arrow and the status bar's coordinates say what is
## needed, and nothing resizes the plot area from frame to frame): the window handles the mouse
## and keys itself, with the plot window's gestures wherever they carry over
## (docs/plot-window.md, "The map"), and moves the view with `core/mapview`:
## wheel zoom about the pointer, `+` / `-`, drag to pan (left or middle
## button), right drag to zoom to a box, arrows to pan (a tenth of the view;
## Shift: a whole view), Ctrl + 0 to fit, Backspace or Alt + Left for back,
## Shift + drag to select the points in a box (and their traces), Ctrl +
## drag to measure a distance. A measure turns the Ruler on, so the button
## lights whichever way the line was started (Ctrl + drag, or a plain drag
## while the button is on). Clicking the lit button turns it off and takes
## the line and its reading away; the next line starts fresh. Esc takes the
## line away and leaves the button on. Esc cancels the
## innermost: a drag, the ruler, the selection. No view loses the survey,
## and a new window size keeps the scale from the top-left corner. Each new
## view goes to `core` (`ckMapView`); the first of a gesture with
## `mapRemember`, so back returns to the view before it.
##
## **Underlays** (GeoTIFF files, `ui/imgui/mapunderlays`): drawn first, under the points, in
## the frame the renderer is given; listed in the Layers list as the group Underlays, a row each.
## With no survey the map is drawn for the underlays that are shown, and Fit fits them.
##
## The image comes from `gpu/mappoints`: each layer's points uploaded once,
## drawn at the level of detail the scale needs, so a pan or a zoom draws at
## once from what the GPU holds. The point under the pointer is described
## (its station, coordinates, the traces and records it belongs to) in a
## popup beside the pointer or in a strip along the map's bottom, as the
## user chooses in the map's settings (the gear); the pointer's coordinates,
## with their units, go to the status bar. A scale bar and a north arrow
## stand in the plot's corners.
##
## **Linked to the plot** (through `core`'s selection only): the points
## under the pointer go to `core` (`ckHoverPoints`), and the plot draws the
## traces recorded there in the hover colour; the plot's hovered trace's
## source and receiver are drawn in it here (`Selection.hoverAt`), and the
## points of the record on show are always marked (its receivers in a
## darker shade, its source larger and outlined). A click on a source shows
## its record (on a receiver of a file of receiver gathers, its gather); on
## any other point it selects the point and its traces. Ctrl + click adds or
## takes out; Shift + click selects the stations along the line from the
## point clicked last. When no point is near the pointer, a filter's mark that
## covers it stands for its station, if that station is shown.

import std/[math, monotimes, strutils]
import imguin/cimgui
import ../../core/app/mapcounts
import ../../core/[explain, foldgrid, foldjobs, geometry, join, mapdocs, optiondocs, state,
  underlayrows]
from ../../core/valuetext import trimFloat
import ../../gpu/mappoints
from ../../gpu/plotimage import maxTextureSize
import ../../view/[maplayers, theme]
import explainmenu, focus, icons, mapfoldui, mapfollow, mapmenu, mapoutput, mapstrip, mapunderlays,
    marks, style
from windows import awMap, beginClosable

export MapRenderer, MapOutput

const
  burstSeconds = 0.6    ## wheel turns or key presses closer than this are one gesture
  boxMinPixels = 4'f32  ## a box narrower than this is no box
  pickRadius = 7'f32    ## how near the pointer a point is found, in pixels at 100 %
  ringWidth = 1.5'f32   ## an open file's ring, pixels at 100 %
  activeReceiverRoom = 1'f32
    ## how much larger than the receivers drawn a receiver of the gather on
    ## show is (a darker disc), pixels at 100 %
  activeSourceSize = 10'f32
    ## its source
  selectedSize = 8'f32
  shotRing = 6'f32
    ## how much wider than its source's disc the ring round a source with a
    ## file in the folder is, pixels at 100 %
  MarkSizes: array[FlagFamily, float32] = [26'f32, 22, 30, 18]
    ## the marks of each kind of finding (failed, amplitude, edits, the
    ## spread), pixels across at 100 %: apart, so marks of two kinds on one
    ## station nest (the spread's triangle inside the amplitude's circle,
    ## inside the failed traces' square, inside the edits' diamond), each
    ## with room inside for its filter's symbol
  Glyphs: array[FlagShape, GlyphKind] = [gkSquare, gkCircle, gkDiamond, gkTriangle]
  MarkStroke = 2.5'f32
    ## their outlines' width
  MarkHalo = 1.5'f32
    ## the halo on each side of it
  hoveredSize = 12'f32
  scalePixels = 150'f32 ## the longest the scale bar may be, at 100 %

type
  MapDragKind = enum
    mdNone, mdPan, mdZoom, mdSelect, mdMeasure

  MapDrag = object
    ## A mouse button held down over the map.
    kind: MapDragKind
    button: cint
    press: ImVec2_c ## where it went down, in ImGui's coordinates
    start: MapView  ## the view then
    moved: bool     ## the pointer moved past ImGui's drag threshold
    adding: bool    ## a box select with Ctrl held too: adds to the selection

  MapGesture = enum
    mgNone, mgWheel, mgKeyZoom, mgKeyPan

  ColourKey = object
    ## What the Colour by discs were made from (`colourKey`).
    gen, survey: int
    by: ColourBy
    side, component: int
    layers: seq[int] ## the survey layers of the coloured side drawn

  MapUi* = object
    ## The map window's own state between frames.
    renderer: MapRenderer
    gpuError: string
    started: bool
    cur: MapView
      ## the view the map shows, with the plot's size last frame
    jumps: int             ## the map's `jumps` last followed
    drag: MapDrag
    ruler: MapRuler        ## the ruler: its button on or off, and its line when one is drawn
    gesture: MapGesture
    gestureAt: float64
    focus: FocusClicks
    hovered: seq[PointRef] ## under the pointer: the nearest point, and others on its spot
    info: seq[PointInfo]   ## what the map says of them
    infoFor: tuple[survey, shots, files, marks, colour, fold: int]
      ## what `info` was made from, besides the points
    sentHover: seq[PointRef]
      ## the hover last sent to `core` (`ckHoverPoints`)
    boxes: seq[tuple[name: string; corners: array[4, Vec2]]]
      ## the template boxes drawn last frame, ImGui's coordinates (for tests)
    near: seq[(MapFilter, int)]
      ## what the marks under the pointer mark (`markedHere`), when the info was made
    pointMenu: MapMenuUi
    rulerText, scaleText: string
    scale: ScaleBar        ## the scale bar drawn last
    plot: Rect
      ## the plot's area last frame, framebuffer pixels
    wanted: MapView        ## a view to give the map next frame (`show`)
    want: bool
    followers: MapFollow
    folds: FoldUi
    strip: MapStripUi
    unders: UnderlayUi     ## the underlays: the tracker, the chooser, the rows
    box: Rect
      ## where the window lay this frame, in its own OS window's coordinates (empty when it
      ## was not drawn); `boxWindow` is that OS window's SDL id (0 for none)
    boxWindow: uint32
    underLim: Bounds
      ## the underlays' bounds the limits were last taken from, when there is no survey
    colourBuilt: ColourKey ## what the discs last uploaded were made from
    colourPts: seq[MapPoint]
    colourInk: seq[Rgba]

proc startGpu*(mu: var MapUi; maxTexture = 0): string =
  ## Makes the map's renderer, with the GL context current and the GL
  ## functions loaded (the plot's `startGpu`). "" when it can draw. The fold levels are
  ## limited to the GPU's largest texture side, or to `maxTexture` when that is smaller
  ## (tests choose).
  mu.started = true
  var side = maxTextureSize()
  if maxTexture > 0: side = min(side, maxTexture)
  mu.folds.setCells(side)
  let (r, err) = newMapRenderer()
  mu.renderer = r
  mu.gpuError = err
  err

proc stopGpu*(mu: var MapUi) =
  ## Frees the GPU objects, with the GL context still current, and stops the underlays'
  ## reader.
  mu.unders.close()
  if mu.renderer.ready: mu.renderer.free()

proc keepForStragglers*(mu: MapUi) {.inline.} =
  ## At a quit that left a thread running: what the fold's count may still read stays.
  mu.folds.keepForStragglers()

proc show*(mu: var MapUi; v: MapView) =
  ## Gives the map the centre and scale of `v` next frame, as a pan or zoom
  ## of the user's would (its pixel size is the map's own).
  mu.wanted = v
  mu.want = true

func mapShown*(mu: MapUi): MapView {.inline.} = mu.cur
  ## The view the map showed last frame (for tests).

func hoveredPoints*(mu: MapUi): lent seq[PointRef] {.inline.} = mu.hovered
  ## The points under the pointer last frame (for tests).

func pointTexts*(mu: MapUi): seq[string] =
  ## What the map said of the points under the pointer, a line each (for
  ## tests).
  for i in mu.info:
    result.add i.title
    for l in i.lines: result.add l

func rulerText*(mu: MapUi): lent string {.inline.} = mu.rulerText
  ## What the ruler says ("1250.0 ft, bearing 090.0°"); "" with none (for tests).

func rulerOn*(mu: MapUi): bool {.inline.} = mu.ruler.on
  ## Whether the Ruler is on: the button is lit, and a plain left drag
  ## measures (for tests).

func scaleText*(mu: MapUi): lent string {.inline.} = mu.scaleText
func scaleBarShown*(mu: MapUi): ScaleBar {.inline.} = mu.scale
  ## The scale bar drawn last: its length (in the unit it names) and its
  ## length in framebuffer pixels.
  ## What the scale bar says ("500 ft"); "" with none (for tests).

func mapMenuTitle*(mu: MapUi): lent string {.inline.} = mu.pointMenu.menuTitle
  ## What the right-click menu said it acts on when it last opened (for tests).

func mapMenuSelect*(mu: MapUi): lent string {.inline.} = mu.pointMenu.menuSelect
  ## Its "Select it and its N traces" item, as drawn last (for tests).

func mapSelectedDrawn*(mu: MapUi): int {.inline.} = mu.followers.selectedCount
  ## The selected points the highlight draws: all of them, or about one a
  ## pixel and a half when there are many (for tests).

func mapMarkCounts*(mu: MapUi; f: MapFilter): tuple[places, glyphs: int] {.inline.} =
  ## Of filter `f`'s marks, the places it marks (a thing at each of its
  ## points) and the glyphs uploaded for them: one a place (for tests).
  mu.followers.markCounts(f)

func mapImagesDrawn*(mu: MapUi): int {.inline.} = mu.renderer.imagesDrawn
  ## How many map images were drawn (an idle map draws none; for tests).

func mapPointsDrawn*(mu: MapUi): int {.inline.} = mu.renderer.pointsDrawn
  ## How many points the last image drew (for tests).

func mapLayersUploaded*(mu: MapUi): int {.inline.} = mu.renderer.layersUploaded
  ## How many layers' points went to the GPU (for tests: a hover uploads none).

proc mapOptions*(mu: MapUi; st: AppState): seq[OptionDoc] =
  ## The window's live option rows, including fold display, underlay progress and ruler state.
  var inputs = MapInputs(rulerOn: mu.ruler.on, underlayPieces: mu.unders.pieces(st))
  for kind in FoldKind:
    inputs.foldLabels[kind] = mu.folds.foldWords(st, kind)
    inputs.foldWhy[kind] = mu.folds.foldWhy(st, kind)
  st.mapDocs(inputs)

func foldLayerLine*(mu: MapUi): lent string {.inline.} = mu.folds.foldLayerLine
  ## The pre-plot fold layer's line in the Layers popover as drawn last (for tests).

func foldLayerLine*(mu: MapUi;
    kind: FoldKind): lent string {.inline.} = mu.folds.foldLayerLine(kind)
  ## The line of fold layer `kind` as drawn last (for tests).

func foldStatus*(mu: MapUi): FoldStatus {.inline.} = mu.folds.foldStatus
  ## The status of the survey and file fold follower.

func foldResult*(mu: MapUi): ref FoldResult {.inline.} = mu.folds.foldResult
  ## The survey and file fold follower's result, or nil.

func surveyFold*(mu: MapUi; st: AppState): ref FoldResult {.inline.} =
  ## The fold at the project's current survey and bin sizes, when known.
  mu.folds.surveyFold(st)

func storedNote*(mu: MapUi): string {.inline.} = mu.folds.storedNote
  ## The line under the fold ticks while Stored fold is on (for tests).

func foldLegendTitle*(mu: MapUi): lent string {.inline.} = mu.folds.foldLegendTitle
  ## The title of the fold colour bar as drawn last (for tests).

func filterLine*(mu: MapUi; kind: MapFilter): lent string {.inline.} = mu.strip.filterLine(kind)
  ## The line of filter `kind` in the Layers popover, as drawn last.

func foldBlocksDrawn*(mu: MapUi): int {.inline.} = mu.renderer.foldDrawn
  ## The blocks of bins the last image's fold layer drew (for tests).

func activeMarked*(mu: MapUi): lent array[PointRole, seq[
    PointRef]] {.inline.} = mu.followers.activeMarked
  ## The points of the gather on show the map marks (for tests).

proc mapImage*(mu: MapUi): (seq[Rgba], int, int) =
  ## The last map image, row by row from the top, and its size (for tests;
  ## with the GL context current).
  let (w, h) = mu.renderer.imageSize
  (mu.renderer.readImage, w, h)

func over*(mu: MapUi; osWindow: uint32; x, y: float32): bool =
  ## Whether the point (`x`, `y`), in the coordinates of the OS window with SDL id `osWindow`,
  ## lies on the map window as it was drawn last: a drop there is meant for the map.
  mu.boxWindow != 0 and mu.boxWindow == osWindow and x >= mu.box.pos.x and
    y >= mu.box.pos.y and x < mu.box.pos.x + mu.box.size.x and
    y < mu.box.pos.y + mu.box.size.y

func underlayRowsShown*(mu: MapUi): lent seq[UnderlayRowView] {.inline.} =
  ## The underlays' rows as the Layers list drew them last (for tests).
  mu.unders.shownRows

func mapPlot*(mu: MapUi): Rect {.inline.} = mu.plot
  ## The plot's area last frame, in framebuffer pixels (for tests).

func templateBoxes*(mu: MapUi): lent seq[tuple[name: string; corners: array[4, Vec2]]] {.inline.} =
  ## The template boxes drawn last frame ("map.template shown", "map.template
  ## hovered"), their corners a few pixels outside the planned stations, in
  ## ImGui's coordinates (for tests).
  mu.boxes

func spreadsShown*(mu: MapUi): (PlannedSpread, PlannedSpread) {.inline.} =
  ## The spreads planned for the record on show and for the shot under the
  ## pointer, as the map drew them last (for tests).
  (mu.followers.spreadShown, mu.followers.spreadHovered)

proc burst(mu: var MapUi; g: MapGesture): bool =
  ## Whether a wheel turn or key press of kind `g` starts a new gesture (for
  ## back): another kind, or a pause since the last one.
  let now = igGetTime()
  result = mu.gesture != g or now - mu.gestureAt > burstSeconds
  mu.gesture = g
  mu.gestureAt = now

func clampTo(p: ImVec2_c; r: Rect): ImVec2_c =
  ImVec2_c(x: clamp(p.x, r.pos.x, r.pos.x + r.size.x), y: clamp(p.y, r.pos.y, r.pos.y + r.size.y))

func v2(p: ImVec2_c): Vec2 {.inline.} = vec2(p.x, p.y)

proc drawBox(a, b: ImVec2_c; c: Rgba) =
  let dl = igGetWindowDrawList()
  let (lo, hi) = (ImVec2_c(x: min(a.x, b.x), y: min(a.y, b.y)),
    ImVec2_c(x: max(a.x, b.x), y: max(a.y, b.y)))
  ImDrawList_AddRectFilled(dl, lo, hi, u32(withAlpha(c, 40)), 0, 0)
  ImDrawList_AddRect(dl, lo, hi, u32(c), 0, 1.5, 0)

proc selectBox(st: AppState; view: MapView; plot: Rect; a, b: ImVec2_c; adding: bool;
    res: var MapOutput) =
  ## Selects the points of the shown layers in the box from `a` to `b`, and
  ## their traces.
  let (p, q) = (view.mapAt(plot, v2(a)), view.mapAt(plot, v2(b)))
  let box = Bounds(minX: min(p.x, q.x), minY: min(p.y, q.y), maxX: max(p.x, q.x),
    maxY: max(p.y, q.y))
  res.commands.add Command(kind: ckSelectPoints, points: st.pointsIn(box),
    pointMode: (if adding: smAdd else: smReplace))

proc sendHover(mu: var MapUi; res: var MapOutput) =
  ## The points under the pointer to `core` when they change (none: off
  ## every point), so the plot lights up the traces recorded there.
  if mu.hovered != mu.sentHover:
    mu.sentHover = mu.hovered
    res.commands.add Command(kind: ckHoverPoints, points: mu.sentHover)

proc handleMouse(mu: var MapUi; st: AppState; after: var MapView; view: MapView; plot: Rect;
    lim: MapLimits; hovered, held: bool; t: Theme; remember, menu: var bool; click: var int;
    res: var MapOutput) =
  ## The wheel and the buttons over the map (the invisible button just drawn
  ## over it). A left press released where it went down is a click: `click`
  ## 1, 2 with Ctrl, 3 with Shift. A right press on the map while its menu is
  ## open (`held`), which closes the menu, starts a right click there too, as
  ## on a desktop: released where it went down, the menu opens again there.
  let io = igGetIO_Nil()
  let mouse = io.MousePos
  # Equal aspect always: Ctrl, Shift and the sideways wheel zoom nothing.
  if hovered and io.MouseWheel != 0 and not io.KeyCtrl and not io.KeyShift:
    after = after.zoomedMap(pow(WheelStep, float64(io.MouseWheel)), view.mapAt(plot,
      v2(mouse)), lim)
    if mu.burst(mgWheel): remember = true
    if mu.drag.kind == mdPan: # go on dragging from here
      mu.drag.start = after
      mu.drag.press = mouse
  if igIsItemActivated():
    for b in [ImGui_MouseButton_Left, ImGui_MouseButton_Middle, ImGui_MouseButton_Right]:
      if mu.drag.kind == mdNone and igIsMouseClicked_Bool(b.cint, false):
        let kind = if b == ImGui_MouseButton_Right: mdZoom
                   elif b == ImGui_MouseButton_Middle: mdPan
                    elif io.KeyShift: mdSelect
                    elif io.KeyCtrl or mu.ruler.on: mdMeasure
                    else: mdPan
        mu.drag = MapDrag(kind: kind, button: b.cint, press: mouse, start: after,
          adding: io.KeyCtrl and io.KeyShift)
  elif held and mu.drag.kind == mdNone and
      igIsMouseClicked_Bool(ImGui_MouseButton_Right.cint, false) and
      igIsItemHovered(ImGui_HoveredFlags_AllowWhenBlockedByPopup.cint):
    mu.drag = MapDrag(kind: mdZoom, button: ImGui_MouseButton_Right.cint, press: mouse,
      start: after)
  if mu.drag.kind == mdNone: return
  let moved = vec2(mouse.x - mu.drag.press.x, mouse.y - mu.drag.press.y)
  if not mu.drag.moved and max(abs(moved.x), abs(moved.y)) > io.MouseDragThreshold:
    mu.drag.moved = true
    if mu.drag.kind == mdPan:
      remember = true
      mu.gesture = mgNone
  let down = igIsMouseDown_Nil(mu.drag.button)
  let (a, b) = (clampTo(mu.drag.press, plot), clampTo(mouse, plot))
  case mu.drag.kind
  of mdNone: discard
  of mdPan:
    if mu.drag.moved:
      after = draggedMap(mu.drag.start, plot, moved, lim)
      igSetMouseCursor(ImGui_MouseCursor_ResizeAll.cint)
    if not down:
      if not mu.drag.moved and mu.drag.button == ImGui_MouseButton_Left.cint and hovered and
          mu.focus.acts:
        click = if io.KeyCtrl: 2 else: 1 # the click that brings the window forward: nothing
      mu.drag = MapDrag()
  of mdZoom:
    if mu.drag.moved and down: drawBox(a, b, t.roles[rlAccent])
    if not down:
      if mu.drag.moved:
        if abs(a.x - b.x) >= boxMinPixels and abs(a.y - b.y) >= boxMinPixels:
          after = view.boxedMap(view.mapAt(plot, v2(a)), view.mapAt(plot, v2(b)), lim)
          remember = true
          mu.gesture = mgNone
      elif hovered:
        menu = true # a right click: the menu
      mu.drag = MapDrag()
  of mdSelect:
    if mu.drag.moved and down: drawBox(a, b, t.roles[rlHighlight])
    if not down:
      if mu.drag.moved and abs(a.x - b.x) >= boxMinPixels and abs(a.y - b.y) >= boxMinPixels:
        selectBox(st, view, plot, a, b, mu.drag.adding, res)
      elif not mu.drag.moved and hovered and mu.focus.acts:
        click = 3 # Shift + click: a range along the line
      mu.drag = MapDrag()
  of mdMeasure:
    if mu.drag.moved:
      mu.ruler.placeRuler(view.mapAt(plot, v2(mu.drag.press)), view.mapAt(plot, v2(b)))
    if not down:
      if not mu.drag.moved and hovered and mu.focus.acts:
        # Ctrl + click adds; a click with the Ruler on, and no drag, selects
        click = if io.KeyCtrl: 2 else: 1
      mu.drag = MapDrag()

proc handleKeys(mu: var MapUi; st: AppState; after: var MapView; view: MapView; plot: Rect;
    lim: MapLimits; hovered: bool; remember: var bool; res: var MapOutput) =
  ## The map's keys, while its window has the focus (docs/plot-window.md).
  let io = igGetIO_Nil()
  if io.WantTextInput: return
  template held(chord: cint): bool = igShortcut_Nil(chord, ImGui_InputFlags_Repeat.cint)
  template once(chord: cint): bool = igShortcut_Nil(chord, 0)
  const
    ctrl = ImGui_Mod_Ctrl.cint
    shift = ImGui_Mod_Shift.cint
    alt = ImGui_Mod_Alt.cint
  let zoomIn = held(ImGui_Key_Equal.cint) or held(shift or ImGui_Key_Equal.cint) or
    held(ImGui_Key_KeypadAdd.cint)
  let zoomOut = held(ImGui_Key_Minus.cint) or held(ImGui_Key_KeypadSubtract.cint)
  let at = if hovered: view.mapAt(plot, v2(io.MousePos)) else: after.centre
  if zoomIn: after = after.zoomedMap(KeyStep, at, lim)
  if zoomOut: after = after.zoomedMap(1 / KeyStep, at, lim)
  if (zoomIn or zoomOut) and mu.burst(mgKeyZoom): remember = true
  var fx, fy = 0.0
  for (key, dx, dy) in [(ImGui_Key_LeftArrow, -1.0, 0.0), (ImGui_Key_RightArrow, 1.0, 0.0),
      (ImGui_Key_UpArrow, 0.0, 1.0), (ImGui_Key_DownArrow, 0.0, -1.0)]:
    if held(key.cint):
      fx += dx * PanStep
      fy += dy * PanStep
    if held(shift or key.cint):
      fx += dx
      fy += dy
  if fx != 0 or fy != 0:
    after = after.steppedMap(fx, fy, lim)
    if mu.burst(mgKeyPan): remember = true
  if once(ctrl or ImGui_Key_0.cint) or once(ctrl or ImGui_Key_Keypad0.cint):
    after = fitMap(lim, after.columns, after.rows)
    remember = true
    mu.gesture = mgNone
  if once(ImGui_Key_Backspace.cint) or once(alt or ImGui_Key_LeftArrow.cint):
    res.commands.add Command(kind: ckMapBack)
  if once(ImGui_Key_Escape.cint): # innermost first: a drag, the ruler, the selection
    if mu.drag.kind != mdNone:
      if mu.drag.kind == mdPan and mu.drag.moved: after = mu.drag.start
      if mu.drag.kind == mdMeasure: mu.ruler.endRulerLine()
      mu.drag = MapDrag()
    elif mu.ruler.shown: mu.ruler.endRulerLine()
    elif st.selection.anySelected or st.selection.points.len > 0 or st.lastTracesKept > 0:
      res.commands.add Command(kind: ckClearSelection)

proc drawScaleBar(mu: var MapUi; view: MapView; pos, size: ImVec2_c; fb: float32;
    lengths: tuple[unit: SurveyUnit; factor: float64]; ink: MapInk; t: Theme;
    marks: var Marks): tuple[lo, hi: ImVec2_c] =
  ## The scale bar in the plot's bottom-left corner, in the unit the map
  ## states lengths in (`shownLengths`), and a north arrow in its top-right one.
  ## Returns the bar's box (empty when there is none).
  let bar = scaleBar(view.perPixel * lengths.factor, float64(scalePixels * fb))
  mu.scaleText = ""
  mu.scale = bar
  if bar.length <= 0: return
  let dl = igGetWindowDrawList()
  let px = float32(bar.pixels) / fb # ImGui pixels
  let text = lengthText(bar.length, lengths.unit.abbreviation)
  mu.scaleText = text
  let ts = igCalcTextSize(text.cstring, nil, false, -1)
  let pad = 6'f32
  let lo = ImVec2_c(x: pos.x + 10, y: pos.y + size.y - 10 - ts.y - 14)
  let hi = ImVec2_c(x: lo.x + max(px, ts.x) + 2 * pad, y: pos.y + size.y - 10)
  ImDrawList_AddRectFilled(dl, lo, hi, u32(withAlpha(ink.background, 210)), 3, 0)
  let y = hi.y - pad - 2
  let (x0, x1) = (lo.x + pad, lo.x + pad + px)
  let c = u32(ink.outline)
  ImDrawList_AddLine(dl, ImVec2_c(x: x0, y: y), ImVec2_c(x: x1, y: y), c, 2)
  for x in [x0, (x0 + x1) / 2, x1]:
    ImDrawList_AddLine(dl, ImVec2_c(x: x, y: y - (if x == (x0 + x1) / 2: 3 else: 6)),
      ImVec2_c(x: x, y: y), c, 1.5)
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: lo.x + pad, y: lo.y + 2), c, text.cstring, nil)
  marks.markRect("map.scale bar", lo, hi)
  result = (lo, hi)
  # north: grid north is up
  let n = ImVec2_c(x: pos.x + size.x - 22, y: pos.y + 12)
  ImDrawList_AddTriangleFilled(dl, ImVec2_c(x: n.x, y: n.y), ImVec2_c(x: n.x - 6, y: n.y + 16),
    ImVec2_c(x: n.x + 6, y: n.y + 16), c)
  let nt = igCalcTextSize("N", nil, false, -1)
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: n.x - nt.x / 2, y: n.y + 18), c, "N", nil)
  marks.markRect("map.north", ImVec2_c(x: n.x - 7, y: n.y), ImVec2_c(x: n.x + 7,
    y: n.y + 18 + nt.y))

proc drawRuler(mu: var MapUi; view: MapView; plot: Rect;
    lengths: tuple[unit: SurveyUnit; factor: float64]; ink: MapInk; t: Theme;
    marks: var Marks) =
  ## The distance measured, from its first point to its second, with its
  ## length and grid bearing beside it.
  mu.rulerText = ""
  if not mu.ruler.on or not mu.ruler.shown: return
  let (a, b) = (view.screenAt(plot, mu.ruler.a), view.screenAt(plot, mu.ruler.b))
  let dl = igGetWindowDrawList()
  let (pa, pb) = (ImVec2_c(x: a.x, y: a.y), ImVec2_c(x: b.x, y: b.y))
  let c = u32(t.roles[rlAccent])
  ImDrawList_AddLine(dl, pa, pb, u32(ink.background), 4)
  ImDrawList_AddLine(dl, pa, pb, c, 2)
  ImDrawList_AddCircleFilled(dl, pa, 3.5, c, 12)
  ImDrawList_AddCircleFilled(dl, pb, 3.5, c, 12)
  let d = distance(mu.ruler.a, mu.ruler.b)
  let br = bearing(mu.ruler.a, mu.ruler.b)
  mu.rulerText = rulerReading(d, lengths) & (if br.isNaN: ""
    else: ", bearing " & align(formatFloat(br, ffDecimal, 1), 5, '0') & "°")
  let ts = igCalcTextSize(mu.rulerText.cstring, nil, false, -1)
  let pad = igGetStyle().FramePadding
  # beside the line's middle, inside the plot
  let at = ImVec2_c(x: clamp((pa.x + pb.x) / 2 + 8, plot.pos.x + pad.x,
    max(plot.pos.x + pad.x, plot.pos.x + plot.size.x - ts.x - pad.x)),
    y: clamp((pa.y + pb.y) / 2 - ts.y - 6, plot.pos.y + pad.y,
    max(plot.pos.y + pad.y, plot.pos.y + plot.size.y - ts.y - pad.y)))
  let lo = ImVec2_c(x: at.x - pad.x, y: at.y - pad.y)
  let hi = ImVec2_c(x: at.x + ts.x + pad.x, y: at.y + ts.y + pad.y)
  ImDrawList_AddRectFilled(dl, lo, hi, u32(t.roles[rlPopup]), igGetStyle().FrameRounding, 0)
  ImDrawList_AddText_Vec2(dl, at, u32(t.roles[rlText]), mu.rulerText.cstring, nil)
  marks.markRect("map.ruler", lo, hi)

func spreadText(sp: PlannedSpread): string =
  ## What a template box says of itself: "X record 77: 1127 receivers
  ## planned", "Generated: 8 receivers planned".
  let what = if sp.domain == rdSource: "receiver" else: "shot"
  result = (if sp.generated: "Generated"
    elif sp.domain == rdSource: "X record " & $sp.record
    else: "O gather " & $sp.record) &
    (if sp.byPlace: " (by the " & (if sp.domain == rdSource: "source" else: "receiver") &
      " at its place)" else: "") & ": " & $sp.stations & " " & what &
    (if sp.stations == 1: "" else: "s") & " planned"
  if sp.unplaced > 0: result.add ", " & $sp.unplaced & " not on the map"

proc drawSpreadBox(mu: var MapUi; sp: PlannedSpread; view: MapView; plot: Rect; c: Rgba;
    ink: MapInk; t: Theme; name: string; below: bool; marks: var Marks) =
  ## The box round spread `sp`'s places, a few pixels outside them, in `c`,
  ## with what it is above its top corner (`below`: below its bottom one, so
  ## two boxes on one line of receivers do not write over each other);
  ## marked `name`.
  if not sp.box.shown: return
  var q: array[4, Vec2]
  for i in 0 .. 3: q[i] = view.screenAt(plot, sp.box.corners[i])
  func unit(a, b: Vec2): Vec2 =
    let n = hypot(b.x - a.x, b.y - a.y)
    if n > 0.5: vec2((b.x - a.x) / n, (b.y - a.y) / n) else: vec2(0, 0)
  var u = unit(q[0], q[1])
  var v = unit(q[0], q[3])
  if u.x == 0 and u.y == 0: u = if v.x == 0 and v.y == 0: vec2(1, 0) else: vec2(-v.y, v.x)
  if v.x == 0 and v.y == 0: v = vec2(-u.y, u.x)
  const pad = 7'f32
  let su = [-1'f32, 1, 1, -1]
  let sv = [-1'f32, -1, 1, 1]
  var e: array[4, ImVec2_c]
  var lo = ImVec2_c(x: Inf, y: Inf)
  var hi = ImVec2_c(x: -Inf, y: -Inf)
  var top = 0
  for i in 0 .. 3:
    e[i] = ImVec2_c(x: q[i].x + pad * (su[i] * u.x + sv[i] * v.x),
      y: q[i].y + pad * (su[i] * u.y + sv[i] * v.y))
    lo = ImVec2_c(x: min(lo.x, e[i].x), y: min(lo.y, e[i].y))
    hi = ImVec2_c(x: max(hi.x, e[i].x), y: max(hi.y, e[i].y))
    let higher = if below: e[i].y > e[top].y else: e[i].y < e[top].y
    if higher or (e[i].y == e[top].y and e[i].x < e[top].x): top = i
  let dl = igGetWindowDrawList()
  for i in 0 .. 3:
    ImDrawList_AddLine(dl, e[i], e[(i + 1) mod 4], u32(withAlpha(ink.background, 200)), 4)
  for i in 0 .. 3:
    ImDrawList_AddLine(dl, e[i], e[(i + 1) mod 4], u32(c), 1.6)
  let text = spreadText(sp)
  let ts = igCalcTextSize(text.cstring, nil, false, -1)
  let y = if below: e[top].y + 3 else: e[top].y - ts.y - 3
  let at = ImVec2_c(x: clamp(e[top].x, plot.pos.x + 2, max(plot.pos.x + 2,
    plot.pos.x + plot.size.x - ts.x - 2)), y: clamp(y, plot.pos.y + 2,
    max(plot.pos.y + 2, plot.pos.y + plot.size.y - ts.y - 2)))
  ImDrawList_AddRectFilled(dl, ImVec2_c(x: at.x - 3, y: at.y - 1), ImVec2_c(x: at.x + ts.x + 3,
    y: at.y + ts.y + 1), u32(withAlpha(ink.background, 215)), 2, 0)
  ImDrawList_AddText_Vec2(dl, at, u32(c), text.cstring, nil)
  marks.markRect(name, lo, hi)
  var drawn: array[4, Vec2]
  for i in 0 .. 3: drawn[i] = vec2(e[i].x, e[i].y)
  mu.boxes.add (name, drawn)

proc drawSpreads(mu: var MapUi; view: MapView; plot: Rect; ink: MapInk; t: Theme;
    marks: var Marks) =
  ## The template boxes: the record on show's in the outline colour, the
  ## shot under the pointer's in the hover colour.
  mu.boxes.setLen 0
  mu.drawSpreadBox(mu.followers.spreadShown, view, plot, ink.outline, ink, t, "map.template shown",
    false, marks)
  if mu.followers.spreadHovered.record != mu.followers.spreadShown.record or
      mu.followers.spreadHovered.generated != mu.followers.spreadShown.generated:
    mu.drawSpreadBox(mu.followers.spreadHovered, view, plot, ink.hover, ink, t,
      "map.template hovered",
      true, marks)

func markSize(f: MapFilter; chosen: float32): float32 {.inline.} =
  ## How far across filter `f`'s mark is, pixels at 100 %, at the `chosen` size.
  MarkSizes[FilterMarks[f].family].scaled(chosen)

func markStyle(t: Theme; f: MapFilter; ink: MapInk; chosen, scale: float32): MapStyle =
  ## How filter `f`'s points are marked, at the `chosen` size and UI scale `scale`.
  let (family, symbol) = FilterMarks[f]
  MapStyle(colour: filterInk(t, f, ink.background), edge: ink.background,
    size: markSize(f, chosen) * scale, edgeWidth: MarkStroke * scale, halo: MarkHalo * scale,
    glyph: Glyphs[FamilyShapes[family]], symbol: GlyphSymbol(ord(symbol)))

func colourReady(st: AppState): bool =
  ## Whether Colour by is on and the copy drawn answers it.
  template m: untyped = st.settings.map
  m.colourBy != cbOff and st.mapCounts.readyFor(m.colourBy, m.colourSide, m.colourComponent)

template followColour(st: AppState) =
  ## Asks for the stored figures Colour by draws.
  st.followMapCounts(st.settings.map.colourBy, st.settings.map.colourSide,
    st.settings.map.colourComponent)

proc colourKey(st: AppState; layers: openArray[MapLayerView]): ColourKey =
  ## What the Colour by discs are made from: the copy, the survey, the question and the
  ## survey layers of the coloured side drawn now (a layer or its group hidden drops it).
  let role = colourRole(st.settings.map.colourSide)
  result = ColourKey(gen: st.mapCounts.generation, survey: st.survey.revision,
    by: st.settings.map.colourBy, side: st.settings.map.colourSide,
    component: st.settings.map.colourComponent)
  for l in layers:
    if l.shown and l.key.kind == mlSurveyFile and l.role == role: result.layers.add int(l.layer)

proc uploadColour(mu: var MapUi; st: AppState; layers: openArray[MapLayerView]) =
  ## Uploads the station-colour discs when anything they are made from changed
  ## (`colourKey`). No-data where unmeasured.
  let key = colourKey(st, layers)
  if mu.colourBuilt == key: return
  mu.colourBuilt = key
  mu.colourPts.setLen 0
  mu.colourInk.setLen 0
  let role = colourRole(st.settings.map.colourSide)
  if st.colourReady:
    for l in layers:
      if not l.shown or l.key.kind != mlSurveyFile or l.role != role: continue
      let i = st.survey.find(l.layer)
      if i < 0: continue
      let ps = st.survey.layers[i].points[role]
      for k in 0 ..< ps.len:
        let station = ps.station[k]
        if station.line.isNaN or station.point.isNaN: continue
        let (x, y) = (ps.index.x(k), ps.index.y(k))
        if x.isNaN or y.isNaN: continue
        mu.colourPts.add mapPoint(x, y)
        mu.colourInk.add st.mapCounts.inkAt(station.line, station.point)
  if mu.started:
    let origin = if mu.colourPts.len > 0: mu.colourPts[0] else: mapPoint(0, 0)
    mu.renderer.setColourPoints(origin, mu.colourPts, mu.colourInk)

func stationTip(st: AppState; mu: MapUi; p: PointRef): string =
  if not st.colourReady: return ""
  let i = st.survey.find(p.layer)
  if i < 0 or p.role != colourRole(st.settings.map.colourSide): return ""
  if st.survey.layers[i].origin != loSurveyFile: return ""
  if p.point notin 0 ..< st.survey.layers[i].points[p.role].len: return ""
  let station = st.survey.layers[i].points[p.role].station[p.point]
  st.mapCounts.tipAt(station.line, station.point)

proc drawColourLegend(st: AppState; pos: ImVec2_c; ink: MapInk; marks: var Marks) =
  ## Draws the published scale with room for its measured labels and the missing swatch.
  if not st.colourReady: return
  let by = st.settings.map.colourBy
  let snr = by == cbSnr
  let limits = st.mapCounts.snrRange
  let showRange = not snr or limits.isSome
  let bounds = limits.get(SnrRange())
  let single = snr and bounds.low == bounds.high
  let title = case by
    of cbSnr: "Mean SNR (dB)"
    of cbFaults: "Faults"
    of cbOff, cbRms: "Mean RMS"
  let low = if snr: trimFloat(bounds.low, 1) else: "0"
  let high = trimFloat(if snr: bounds.high else: st.mapCounts.maxValue, 1)
  let missing = if snr: "not measured" else: "no data"
  let dl = igGetWindowDrawList()
  let ts = igCalcTextSize(title.cstring, nil, false, -1)
  let ls = igCalcTextSize(low.cstring, nil, false, -1)
  let hs = igCalcTextSize(high.cstring, nil, false, -1)
  let ms = igCalcTextSize(missing.cstring, nil, false, -1)
  let pad = 6'f32
  let barW = max(110'f32, ls.x + 8 + hs.x)
  let barH = 10'f32
  let swatch = 10'f32
  let titleGap = ts.y / 8
  let labelGap = 1'f32
  let rowGap = 3'f32
  let rowW = max(barW, ms.x + 8 + swatch)
  let w = max(rowW, ts.x) + 2 * pad
  let scaleH = if showRange: barH + labelGap + hs.y + rowGap else: 0'f32
  let h = ts.y + titleGap + scaleH + max(ms.y, swatch) + 2 * pad
  let lo = ImVec2_c(x: pos.x + 10, y: pos.y + 10)
  let hi = ImVec2_c(x: lo.x + w, y: lo.y + h)
  ImDrawList_AddRectFilled(dl, lo, hi, u32(withAlpha(ink.background, 210)), 3, 0)
  let c = u32(ink.outline)
  let x = lo.x + pad
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x, y: lo.y + pad), c, title.cstring, nil)
  let y0 = lo.y + pad + ts.y + titleGap
  var swatchY = y0
  var label = "map.colour legend " & title.toLowerAscii & " "
  if showRange:
    for k in 0..<32:
      let a = x + barW * float32(k) / 32
      let b = x + barW * float32(k + 1) / 32
      let fraction = if single: 0.5 else: float64(k) / 31
      let col = attrColour(fraction, 1, true)
      ImDrawList_AddRectFilled(dl, ImVec2_c(x: a, y: y0), ImVec2_c(x: b + 0.5, y: y0 + barH),
        u32(col), 0, 0)
    if single:
      ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x + (barW - hs.x) / 2, y: y0 + barH + labelGap),
        c, low.cstring, nil)
      label.add low
    else:
      let y = y0 + barH + labelGap
      let lowPos = ImVec2_c(x: x, y: y)
      let highPos = ImVec2_c(x: x + barW - hs.x, y: y)
      ImDrawList_AddText_Vec2(dl, lowPos, c, low.cstring, nil)
      ImDrawList_AddText_Vec2(dl, highPos, c, high.cstring, nil)
      marks.markRect("map.colour low", lowPos, ImVec2_c(x: x + ls.x, y: y + ls.y))
      marks.markRect("map.colour high", highPos, ImVec2_c(x: x + barW, y: y + hs.y))
      label.add low & " .. " & high
    swatchY += scaleH
  else:
    label.add missing
  let swatchLo = ImVec2_c(x: x + rowW - swatch, y: swatchY)
  let swatchHi = ImVec2_c(x: x + rowW, y: swatchY + swatch)
  ImDrawList_AddRectFilled(dl, swatchLo, swatchHi, u32(ColourNone), 0, 0)
  marks.markRect("map.colour missing swatch", swatchLo, swatchHi)
  marks.markRect("map.colour missing", ImVec2_c(x: x, y: swatchY),
    ImVec2_c(x: x + ms.x, y: swatchY + ms.y))
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: x, y: swatchY), c, missing.cstring, nil)
  marks.markRect("map.colour legend", lo, hi)
  marks.markRect(label, lo, hi)

proc drawPlot(mu: var MapUi; st: AppState; layers: openArray[MapLayerView]; ink: MapInk;
    t: Theme; marks: var Marks; res: var MapOutput; ask: MapAskKind) =
  ## The map's plot and the mouse and keys over it.
  # With no survey the map is of the underlays shown: they are its limits.
  let hiddenUnder = mgUnderlays in st.settings.map.hiddenGroups
  let onUnderlays = st.map.limits.bounds.isEmpty and st.anyDrawn(hiddenUnder)
  let lim = if onUnderlays: mapLimits(st.bounds(hiddenUnder)) else: st.map.limits
  var remember = false
  if mu.jumps != st.map.jumps: # back, a new survey: a drag does not undo it
    mu.cur = st.map.view
    mu.jumps = st.map.jumps
    mu.drag = MapDrag()
  var next = mu.cur
  if lim.bounds != mu.underLim:
    # The underlays shown changed: a view of all of what was there shows all of what is.
    if next.isSet and onUnderlays and next.showsAll(mapLimits(mu.underLim)):
      next = fitMap(lim, next.columns, next.rows)
    if onUnderlays: mu.underLim = lim.bounds
    else: mu.underLim.reset()
  if mu.want: # a view asked for from outside the window (agent control)
    next.centre = mu.wanted.centre
    if mu.wanted.perPixel > 0: next.perPixel = mu.wanted.perPixel
    next = keptMap(next, lim)
    mu.want = false
    remember = true
  case ask
  of maNone: discard
  of maFit:
    next = fitMap(lim, next.columns, next.rows)
    remember = true
    mu.gesture = mgNone
  of maZoomIn, maZoomOut:
    next = next.zoomedMap((if ask == maZoomIn: KeyStep else: 1 / KeyStep), next.centre, lim)
    if mu.burst(mgKeyZoom): remember = true
  let units = st.unitsOf # of coordinates
  let lengths = st.shownLengths # of the scale bar and the ruler
  let infoRows = if st.settings.map.info == miStrip: 2 else: 0
  let lineH = igGetTextLineHeightWithSpacing()
  let avail = igGetContentRegionAvail()
  ImPlot_PushStyleColor_Vec4(ImPlot_Col_PlotBg.cint, vec4(ink.background))
  const flags = ImPlot_Flags_NoTitle.cint or ImPlot_Flags_NoLegend.cint or
    ImPlot_Flags_NoMenus.cint or ImPlot_Flags_NoMouseText.cint or ImPlot_Flags_NoInputs.cint
  var menu = false
  let held = menuOpen() # the map's menu, opened by a right click
  let plotH = max(1'f32, avail.y - float32(infoRows) * lineH - (if infoRows > 0: 4 else: 0))
  if ImPlot_BeginPlot("##map", ImVec2_c(x: max(1, avail.x), y: plotH), flags):
    # No values, ticks or titles on the axes (the scale bar, the north arrow
    # and the status bar's coordinates say what is needed), so nothing sizes
    # the plot area from one frame to the next: it is the plot's from the first.
    const axis = ImPlot_AxisFlags_NoMenus.cint or ImPlot_AxisFlags_NoDecorations.cint
    ImPlot_SetupAxis(ImAxis_X1.cint, nil, axis)
    ImPlot_SetupAxis(ImAxis_Y1.cint, nil, axis)
    let b = lim.bounds
    let shown = if next.isSet: next.visible else: b
    ImPlot_SetupAxesLimits(shown.minX, shown.maxX, shown.minY, shown.maxY,
      ImPlot_Cond_Always.cint)
    ImPlot_SetupFinish()
    let limits = ImPlot_GetPlotLimits(ImAxis_X1.cint, ImAxis_Y1.cint)
    let pos = ImPlot_GetPlotPos()
    let size = ImPlot_GetPlotSize()
    let fb = igGetIO_Nil().DisplayFramebufferScale
    let (columns, rows) = (int(round(size.x * fb.x)), int(round(size.y * fb.y)))
    var pick = pickRadius # grows with the items the layers draw
    var view = next
    (view.columns, view.rows) = (columns, rows)
    marks.markRect("map.data", pos, ImVec2_c(x: pos.x + size.x, y: pos.y + size.y))
    let origin = igGetMainViewport().Pos # framebuffer pixels of the main window, as marks
    mu.plot = Rect(pos: vec2((pos.x - origin.x) * fb.x, (pos.y - origin.y) * fb.y),
      size: vec2(size.x * fb.x, size.y * fb.y))
    if mu.gpuError.len == 0 and mu.started and next.isSet:
      st.followColour()
      st.followMapFold(st.settings.map.foldStored)
      mu.followers.followHighlight(mu.renderer, st, view,
        not st.map.shown(HighlightKey), mu.hovered)
      mu.followers.followMarks(mu.renderer, st)
      let s = fb.x
      var frame = MapFrame(area: Bounds(minX: limits.X.Min, minY: limits.Y.Min,
        maxX: limits.X.Max, maxY: limits.Y.Max), columns: columns, rows: rows,
        background: ink.background, highlight: mu.followers.highlightRev,
        survey: st.survey.revision,
        active: [MapStyle(colour: ink.roles[prSource], edge: ink.outline,
          size: activeSourceSize * s, edgeWidth: s), MapStyle(colour: ink.active)],
        selected: MapStyle(colour: ink.selected, edge: ink.outline, size: selectedSize * s,
          edgeWidth: s),
        hovered: MapStyle(colour: ink.hover, edge: ink.outline, size: hoveredSize * s,
          edgeWidth: 1.5 * s))
      # The record's receivers a pixel larger than the receivers drawn, so
      # the spread darkens what is there and covers nothing else.
      let pixel = view.perPixel * float64(s) # survey units a pixel at 100 %
      var receivers = MinMarker
      var biggest = 0'f32 # the largest item drawn, for what marks one
      for l in layers:
        if l.shown and l.key.kind != mlHighlight:
          biggest = max(biggest, itemSize(l, pixel))
          if l.role == prReceiver:
            receivers = max(receivers, markerSize(l.spacing, pixel).scaled(l.scale))
      frame.active[prReceiver].size = (receivers + activeReceiverRoom) * s
      # A highlight is never smaller than what it marks: the fixed size, or
      # the largest item drawn and the margin it has over a disc at its largest.
      frame.active[prSource].size =
        max(activeSourceSize, biggest + activeSourceSize - MaxMarker) * s
      frame.selected.size = max(selectedSize, biggest + selectedSize - MaxMarker) * s
      frame.hovered.size = max(hoveredSize, biggest + hoveredSize - MaxMarker) * s
      pick = max(pickRadius, biggest / 2 + 2)
      # A source with a file in the folder: ringed, a little outside its disc.
      var sources = MinMarker
      for l in layers:
        if l.shown and l.key.kind == mlSurveyFile and l.role == prSource:
          sources = max(sources, markerSize(l.spacing, pixel).scaled(l.scale))
      frame.marks = @[MapStyle(colour: ink.outline, edge: ink.outline,
        size: (sources + shotRing) * s, edgeWidth: 1.5 * s, shape: skRing)]
      # A point a filter marks: its glyph (`FilterMarks`) in its kind's colour,
      # of a size on the screen that holds at every zoom, over the highlight,
      # with a halo of the background round it so it reads over the stations.
      frame.marksAbove = frame.marks.len
      let markScale = st.map.scaleOf(MarksKey)
      for f in MapFilter: # (in the order `followMarks` gives their sets)
        if f in st.settings.map.filters: frame.marks.add markStyle(t, f, ink, markScale, s)
      frame.marked = mu.followers.marksRev
      let colourOn = st.colourReady
      let coloured = colourRole(st.settings.map.colourSide)
      var colourDisc = MaxMarker
      for l in layers:
        if colourOn and l.shown and l.key.kind == mlSurveyFile and l.role == coloured:
          colourDisc = max(colourDisc, markerSize(l.spacing, pixel).scaled(l.scale))
      if colourOn:
        frame.colourGen = st.mapCounts.generation
        frame.colourSize = (colourDisc + 2) * s
        mu.uploadColour(st, layers)
      for l in layers:
        if l.shown and l.key.kind != mlHighlight and
            not (colourOn and l.key.kind == mlSurveyFile and l.role == coloured):
          let disc = markerSize(l.spacing, pixel).scaled(l.scale)
          let ring = ringSize(l.spacing, pixel).scaled(l.scale)
          frame.draws.add MapDraw(layer: l.layer, role: l.role, style:
            if l.shape == msRing and ring >= MaxMarker * l.scale:
              MapStyle(colour: l.colour, edge: l.colour, size: ring * s,
                edgeWidth: ringWidth * s, shape: skRing)
            elif l.shape == msRing: MapStyle(colour: l.colour, size: ring * s)
            elif l.shape == msDiamond:
              MapStyle(colour: l.colour, size: itemSize(l, pixel) * s, shape: skDiamond)
            else: MapStyle(colour: l.colour, size: disc * s))
      frame.fold = mu.folds.foldFrame(mu.renderer, st, frame.area, (limits.X.Max - limits.X.Min) /
          float64(columns))
      mu.unders.sync(st, mu.renderer.underlayGpu, frame.area,
        (limits.X.Max - limits.X.Min) / float64(columns), hiddenUnder, getMonoTime())
      frame.underlays = mu.unders.draws(st, hiddenUnder)
      let tex = mu.renderer.render(frame, st.survey)
      if tex != 0:
        ImPlot_PlotImage("##points", ImTextureRef_c(internal_TexID: ImTextureID(tex)),
          ImPlotPoint_c(x: limits.X.Min, y: limits.Y.Min),
          ImPlotPoint_c(x: limits.X.Max, y: limits.Y.Max),
          # ImPlot puts uv0 at (x min, y max), the top: the image's last row, north
          ImVec2_c(x: 0, y: 1), ImVec2_c(x: 1, y: 0), ImVec4_c(x: 1, y: 1, z: 1, w: 1),
          ImPlot_ItemFlags_NoFit.cint)
    ImPlot_EndPlot()
    let plot = Rect(pos: vec2(pos.x, pos.y), size: vec2(size.x, size.y))
    igSetCursorScreenPos(pos)
    discard igInvisibleButton("##mapinput", size, ImGui_ButtonFlags_MouseButtonLeft.cint or
      ImGui_ButtonFlags_MouseButtonRight.cint or ImGui_ButtonFlags_MouseButtonMiddle.cint)
    let hovered = igIsItemHovered(0)
    # A new plot size keeps the scale from the top left, but a map that shows
    # the whole survey goes on showing all of it (a map has no scroll bars to
    # reach what a smaller plot would cut off); a view never set fits.
    var after = if not next.isSet: fitMap(lim, columns, rows)
      elif columns == next.columns and rows == next.rows: view
      elif next.showsAll(lim): fitMap(lim, columns, rows)
      else: next.resizedMap(columns, rows, lim)
    let dl = igGetWindowDrawList()
    ImDrawList_PushClipRect(dl, pos, ImVec2_c(x: pos.x + size.x, y: pos.y + size.y), true)
    var click = 0
    mu.handleMouse(st, after, view, plot, lim, hovered, held, t, remember, menu, click, res)
    mu.handleKeys(st, after, view, plot, lim, hovered, remember, res)
    # The point under the pointer, and what the map says of it. While the
    # map's menu is open, what was under the pointer at the right click is
    # held: its points stay the hover (drawn so here, their traces lit up in
    # the plot), and what the map says of them and the status bar's
    # coordinates are what they were then, wherever the pointer goes over
    # the menu.
    var under: seq[PointRef] = @[]
    var near: seq[(MapFilter, int)] = @[] # what the marks under the pointer mark
    var foldBin = -1
    let drawn = mu.folds.foldNow(st)
    let foldShown = not drawn.isNil
    if held:
      under = mu.pointMenu.menuPoints
      near = mu.near
      foldBin = mu.folds.foldBin
      res.cursor = mu.pointMenu.menuCursor
    elif hovered and mu.drag.kind in {mdNone, mdMeasure}:
      let m = igGetIO_Nil().MousePos
      let at = view.mapAt(plot, v2(m))
      if foldShown: foldBin = drawn[].binAt(at.x, at.y)
      res.cursor = coordinatesText(at, view.perPixel, units)
      # survey units of half a pixel at 100 %
      let perMark = view.perPixel * float64(fb.x) / 2
      let chosen = st.map.scaleOf(MarksKey)
      near = mu.followers.markedHere(at, proc (f: MapFilter): float64 =
        float64(markSize(f, chosen)) * perMark)
      under = st.pointsUnder(at, float64(pick) * view.width / float64(max(size.x, 1)),
        mu.followers.nearestMark)
    elif hovered:
      res.cursor = coordinatesText(view.mapAt(plot, v2(igGetIO_Nil().MousePos)),
        view.perPixel, units)
    let infoFor = (st.survey.revision, st.shots.revision, st.sessions.len, mu.followers.marksRev,
      st.mapCounts.generation, mu.folds.storedRevision)
    if foldBin >= 0 and not foldShown: foldBin = -1
    if under != mu.hovered or infoFor != mu.infoFor or near != mu.near or
        foldBin != mu.folds.foldBin or
        (foldShown and mu.folds.foldFrameChanged(st)):
      mu.folds.foldBin = foldBin
      # (what it says may have changed too)
      mu.hovered = under
      mu.infoFor = infoFor
      mu.near = near
      mu.info.setLen 0
      for i in 0 ..< min(under.len, 3):
        mu.info.add st.pointInfo(under[i], units)
        mu.info[^1].lines.add mu.followers.filterLines(st, under[i])
        let said = stationTip(st, mu, under[i])
        if said.len > 0: mu.info[^1].lines.add said
      # Where marks crowd onto one spot (zoomed out), how many of each lie
      # under the pointer, when that is more than the point described says.
      let said = if under.len > 0: mu.followers.filterLines(st, under[0]) else: @[]
      mu.info.addNearInfo(near, said)
      if foldBin >= 0 and not drawn.isNil:
        if mu.info.len == 0: mu.info.add PointInfo(title: drawn[].layerTitle(st.unitsOf))
        mu.info[0].lines.add mu.folds.foldBinLine(drawn, foldBin, st.unitsOf)
    mu.sendHover(res)
    # A click on a source shows its record (on a receiver in a file of
    # receiver gathers, its gather; on a source of a receiver gather, the
    # gather of its first trace, its traces selected); on a shot log's point it
    # chooses the rows of the shot and their traces; on any other point it selects the
    # point and its traces. Ctrl + click adds or takes out; Shift + click
    # selects the stations along the line from the point clicked last.
    if click > 0 and under.len > 0:
      let c = if click == 3: Command(kind: ckSelectPoints, points: @[under[0]],
                pointMode: smRange)
              elif click == 2: Command(kind: ckSelectPoints, points: under, pointMode: smToggle)
              elif st.opensRecord(under[0]): Command(kind: ckShowPoints, points: under)
              else: Command(kind: ckSelectPoints, points: under, pointMode: smReplace,
                jump: under[0].role == prSource)
      res.commands.add c
    if menu:
      mu.pointMenu.captureMenu(st, under, mu.info, res.cursor)
    if view.isSet:
      mu.followers.followSpreads(st, mu.hovered)
      mu.drawSpreads(view, plot, ink, t, marks)
      mu.drawRuler(view, plot, lengths, ink, t, marks)
      let scale = mu.drawScaleBar(view, pos, size, fb.x, lengths, ink, t, marks)
      mu.folds.drawFoldLegend(mu.renderer.foldKey, st, pos, size, scale, st.unitsOf, ink, marks)
      drawColourLegend(st, pos, ink, marks)
      if mu.hovered.len > 0:
        let said = stationTip(st, mu, mu.hovered[0])
        if said.len > 0:
          marks.markRect(said, pos, ImVec2_c(x: pos.x + 8, y: pos.y + 8))
    if (hovered or held) and mu.info.len > 0 and st.settings.map.info == miPopup and
        mu.drag.kind == mdNone:
      # (beside the menu, not under it)
      mu.pointMenu.drawHoverInfo(mu.info, held, pos, size, t, marks)
    ImDrawList_PopClipRect(dl)
    marks.markRect("map.explain", pos, ImVec2_c(x: pos.x + size.x, y: pos.y + size.y))
    explainShow("map.explain", marks,
      explain(pkMap, st.mapFacts(units, lengths.unit.abbreviation)))
    mu.cur = after
    if after != st.map.view:
      res.commands.add Command(kind: ckMapView, mapView: after, mapRemember: remember)
  ImPlot_PopStyleColor(1)
  if infoRows > 0: # the strip along the bottom: always there, so the plot keeps its size
    igSetCursorPosY(igGetCursorPosY() + 2)
    igBeginGroup()
    if mu.info.len > 0:
      var lines: seq[string]
      for i in mu.info.merged:
        if i.title.len > 0 and lines.len > 0: lines.add i.title
        lines.add i.lines
      igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(t.roles[rlAccent]))
      igTextUnformatted(mu.info[0].title.cstring, nil)
      igPopStyleColor(1)
      igSameLine(0, 12)
      igTextUnformatted((if lines.len > 0: lines[0] else: "").cstring, nil)
      igTextUnformatted((if lines.len > 1: lines[1 .. ^1].join("   ") else: "").cstring, nil)
    else:
      igTextDisabled("Point at a source or a receiver for its station, coordinates and traces.")
      igTextUnformatted("", nil)
    igEndGroup()
    marks.mark("map.info")
  mu.pointMenu.drawMapMenu(st, menu, marks, res)

proc centred(text: string; c: Rgba) =
  let avail = igGetContentRegionAvail()
  let w = min(igCalcTextSize(text.cstring, nil, false, -1).x, avail.x)
  let at = igGetCursorPos()
  igSetCursorPos(ImVec2_c(x: at.x + max(0, (avail.x - w) / 2), y: at.y + avail.y / 2 - 10))
  igPushStyleColor_Vec4(ImGui_Col_Text.cint, vec4(c))
  igPushTextWrapPos(igGetCursorPosX() + w + 1)
  igTextUnformatted(text.cstring, nil)
  igPopTextWrapPos()
  igPopStyleColor(1)

proc pollGridFolders*(mu: var MapUi; st: var AppState) =
  ## Handles grid job results while the Map window or its chooser is closed, and keeps
  ## the station-colour copy moving.
  mu.unders.pollGridFolders(st)
  st.followColour()
  st.followMapFold(st.settings.map.foldStored)

proc drawMap*(mu: var MapUi; id: string; st: AppState; t: Theme; marks: var Marks): MapOutput =
  ## The map window, titled "Map" with the ImGui ID `id` (`"###" & id`),
  ## marked "map": its strip, then the map or a note when there is no survey.
  let title = IconMap & "  Map###" & id
  # Arrow keys pan the map, so they do not move ImGui's keyboard focus here;
  # the wheel zooms, so it does not scroll the window.
  const windowFlags = ImGui_WindowFlags_NoNavInputs.cint or
    ImGui_WindowFlags_NoScrollWithMouse.cint or ImGui_WindowFlags_NoScrollbar.cint
  var drawn = false
  mu.box = Rect()
  mu.boxWindow = 0
  if beginClosable(awMap, title.cstring, windowFlags):
    block:
      let vp = igGetWindowViewport()
      let (at, size) = (igGetWindowPos(), igGetWindowSize())
      if vp != nil and vp.PlatformHandle != nil:
        mu.boxWindow = uint32(cast[uint](vp.PlatformHandle))
        mu.box = Rect(pos: vec2(at.x - vp.Pos.x, at.y - vp.Pos.y), size: vec2(size.x, size.y))
    mu.focus.watch()
    igSetScrollX_Float(0)
    igSetScrollY_Float(0)
    marks.markWindow("map")
    mu.folds.follow(st)
    let ink = mapInk(t, st.settings.plot.display.colours, st.settings.plot.display.custom)
    let layers = mapLayers(st, ink)
    mu.followers.refreshHits(st)
    var points = 0
    for l in layers: points += l.points
    let hiddenUnder = mgUnderlays in st.settings.map.hiddenGroups
    let underlays = st.anyDrawn(hiddenUnder)
    let strip = mu.strip.drawStrip(st, layers, mu.followers.hits, mu.ruler.on, t,
      mu.folds, mu.unders, marks)
    result = strip.output
    if strip.rulerClicked:
      mu.ruler.clickRuler()
      if not mu.ruler.on: mu.rulerText = ""
    if mu.gpuError.len > 0:
      centred("The map cannot be drawn: " & mu.gpuError, t.roles[rlError])
    elif points == 0 and not underlays:
      mu.hovered.setLen 0
      mu.info.setLen 0
      mu.underLim.reset()
      centred("No survey on the map yet: open SPS or SEG P1 files (File > Open, or drop " &
        "them on the window), or a seismic file whose traces carry coordinates.",
        t.roles[rlTextDim])
    else:
      mu.drawPlot(st, layers, ink, t, marks, result, strip.ask)
      drawn = true
    mu.unders.drawChooser(st, t, marks, result.commands, result.needCatalog)
  mu.focus.settle()
  igEnd()
  # No map this frame (hidden behind another tab, nothing to draw): its
  # pointer lights nothing up in the plot.
  if not drawn: mu.hovered.setLen 0
  mu.sendHover(result)
