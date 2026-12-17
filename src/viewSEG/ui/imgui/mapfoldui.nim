## Fold layer controls, job followers, and drawing state for the map window.

import std/[bitops, math]
import imguin/cimgui
import ../../core/app/[foldcopy, mapfold]
import ../../core/[foldactual, foldgrid, foldjobs, state]
import ../../gpu/mappoints
import ../../view/[maplayers, theme]
import mapoutput, marks, style

type
  FoldUi* = object                                     ## State owned by the fold layers.
    fold: FoldTracker                                  ## The survey or file fold job and result.
    foldGrid: FoldGrid                                 # `fold.shown` with the levels made for it
    foldFor: int                                       # the display stamp of `foldGrid`
    foldBin: int                                       # the fold bin under the pointer; -1 for none
    foldCells: int = SafeCells
      # the most blocks along a side of a fold level the GPU takes
    foldSpans: seq[FoldSpan] # the runs of fold blocks the view touches (kept between frames)
    foldLabel: string # the pre-plot layer's line in the Layers popover, as drawn last
    foldLabels: array[FoldKind, string]                # each fold layer's line, as drawn last
    foldActual: ref ActualInputs # the files the recorded fold counts, as built for `foldStamp`
    foldStamp: int
    foldStampSet: bool
    foldLegend: string                                 ## The title of the colour bar drawn last.
    foldBufs: tuple[along, across: array[24, char]]
    foldBufsFor: tuple[along, across: float64]         # the settings the text boxes show
    foldBufsSet: bool
    foldSplitBufs: tuple[offsets: array[160, char]; sectors: array[8, char]]
    foldSplitFor: tuple[offsets: string; sectors: int] # the settings the text boxes show
    foldSplitSet: bool
    foldSplitError: tuple[offsets, sectors: string]
    stored: StoredFold                                 # the stored fold layer drawn
    diffWhy: string # why the stored difference cannot be drawn (`differenceWhy`)
    storedSaid: string                                 # the note under the Stored fold ticks

proc keepForStragglers*(fu: FoldUi) =
  ## Keeps fold data alive for jobs still running at quit.
  fu.fold.keepForStragglers()
  fu.stored.keepForStragglers()

proc setCells*(fu: var FoldUi; side: int) {.inline.} =
  ## Sets the fold grid limit from the available texture side.
  fu.foldCells = cellLimit(side)

func foldBin*(fu: FoldUi): int {.inline.} =
  ## Returns the cached pointer bin from the map info box.
  fu.foldBin

proc `foldBin=`*(fu: var FoldUi; bin: int) {.inline.} =
  ## Caches the pointer bin used to build the map info box.
  fu.foldBin = bin

func storedRevision*(fu: FoldUi): int {.inline.} =
  ## Returns the revision of the stored fold follower.
  fu.stored.revision

func foldLayerLine*(fu: FoldUi): lent string {.inline.} =
  ## Returns the most recently drawn pre-plot row label.
  fu.foldLabel

func foldLayerLine*(fu: FoldUi; kind: FoldKind): lent string {.inline.} =
  ## Returns the most recently drawn row label for `kind`.
  fu.foldLabels[kind]

func foldStatus*(fu: FoldUi): FoldStatus {.inline.} =
  ## The status of the survey and file fold follower.
  fu.fold.status

func foldResult*(fu: FoldUi): ref FoldResult {.inline.} =
  ## The survey and file fold follower's result, or nil.
  fu.fold.shown

func storedNote*(fu: FoldUi): string {.inline.} =
  ## Returns the note under the fold rows while Stored fold is on.
  fu.storedSaid

func foldLegendTitle*(fu: FoldUi): lent string {.inline.} =
  ## Returns the most recently drawn fold colour bar title.
  fu.foldLegend

const
  foldTip = "Off by default. The pre-plot fold: how many source-receiver pairs the " &
    "relation (X) records plan for each bin of a grid laid on the survey's midpoints, as a " &
    "heat map under the points. The grid follows the receiver lines; the bin is half the " &
    "receiver interval by half the source interval unless you give one below. One fold layer " &
    "is drawn at a time: ticking one unticks the others."
  actualTip = "Off by default. The fold of the traces recorded in the seismic files the Files " &
    "window lists (its subfolders' files when it includes them), over the same bins as the " &
    "pre-plot fold. Each trace is counted once, at the midpoint of its source and receiver " &
    "(the map's survey and the station moves applied in memory; the files are not changed); " &
    "traces that are not live, that have no positions or that fall outside the grid are left " &
    "out and counted; killed traces (yours or a trace rule's) are counted like any other, and " &
    "their number is told. A file reached twice through a link is counted once, " &
    "but copies of one recording in the folder (a converted copy beside its original) are " &
    "counted twice. Files are read with the default options, also one opened with Reopen " &
    "with options. One fold layer is drawn at a time: ticking one unticks the others."
  differenceTip = "Off by default. The pre-plot fold less the recorded fold, per bin: " &
    "positive is short of the plan (red), negative is more than planned (blue), 0 (as planned) " &
    "is a light grey; a bin with neither a plan nor a trace is left clear. " &
    "The files are those of the recorded fold layer. One fold layer is drawn at a time: " &
    "ticking one unticks the others."
  splitTip = "Restricts the fold layers to one class of offsets (the distance from source to " &
    "receiver; the edges are in the survey's length unit, such as 0, 1000, 2000, 4000: a " &
    "class holds its first edge up to but not including the next) or to one sector of the " &
    "bearing from source to receiver (2 to 36 sectors, the first starting at north, " &
    "clockwise; many sectors on a fine grid need much memory, and are refused beyond the " &
    "budget). Draw one of them, or All. Only one restriction applies at a time: " &
    "choosing an offset class sets the azimuth to All, and the reverse. The recorded fold " &
    "of every class is counted at once, so another class draws without reading the files " &
    "again."
  FoldNames: array[FoldKind, string] = ["Pre-plot fold", "Actual fold", "Fold difference"]

func foldOn(m: MapOptions; kind: FoldKind): bool =
  case kind
  of fkPreplot: m.foldLayer
  of fkActual: m.foldActual
  of fkDifference: m.foldDifference

func foldAny(m: MapOptions): bool = m.foldLayer or m.foldActual or m.foldDifference

func foldKindOf(m: MapOptions): FoldKind =
  ## The layer drawn: the difference, else the recorded fold, else the pre-plot.
  if m.foldDifference: fkDifference elif m.foldActual: fkActual else: fkPreplot

proc foldWords(fu: FoldUi; st: AppState; kind: FoldKind): string =
  ## The line of fold layer `kind` in the Layers popover.
  let name = FoldNames[kind]
  if not st.settings.map.foldOn(kind): return name
  if st.settings.map.foldStored and kind != fkPreplot: # (stored pre-plot: the survey's layer)
    if st.mapFold.failed.len > 0 or fu.stored.failed.len > 0 or fu.stored.why.len > 0:
      return name
    let stored = fu.stored.shown
    if stored.isNil or stored.kind != kind: return name & ": reading..."
    let most = if stored.kind == fkDifference: ": largest " & $stored.maxFold
               else: ": max fold " & $stored.maxFold
    return name & most
  let r = fu.fold.shown
  let most = if r.isNil: "" elif r.kind == fkDifference: ": largest " & $r.maxFold
             else: ": max fold " & $r.maxFold
  case fu.fold.status
  of fmComputing: name & (if fu.fold.updating: most & ", updating..." else: ": computing...")
  of fmReady: name & most
  else: name

proc foldWant(fu: var FoldUi; st: AppState): FoldWant =
  ## What the follower is asked for this frame: the layer ticked and, for the recorded fold
  ## and the difference, the files to count (built again only when the stamp moved).
  let m = st.settings.map
  result = FoldWant(kind: m.foldKindOf, on: m.foldAny, maxCells: fu.foldCells,
    scope: st.fileList.folder & "|" & $st.fileList.recursive,
    split: splitOf(m.foldOffsets, m.foldOffsetClass, m.foldSectors, m.foldSector))
  if result.on and result.kind != fkPreplot:
    result.why = actualReason(st)
    result.waiting = result.why == Listing
    if result.why.len == 0:
      let stamp = actualStamp(st)
      if fu.foldActual.isNil or not fu.foldStampSet or stamp != fu.foldStamp:
        fu.foldActual = actualInputs(st)
        (fu.foldStamp, fu.foldStampSet) = (stamp, true)
      result.actual = fu.foldActual
      result.stamp = stamp
    else:
      result.stamp = -1 - result.why.len

func boxText(v: float64): string = (if v > 0: $v else: "")

proc fillText(buf: var openArray[char]; text: string) =
  for i in 0 ..< buf.len: buf[i] = '\0'
  for i in 0 ..< min(text.len, buf.len - 1): buf[i] = text[i]

func bufText(buf: openArray[char]): string =
  for c in buf:
    if c == '\0': break
    result.add c

proc splitBox(id: string; buf: var openArray[char]; hint: string; chars: int): bool =
  ## A text box `chars` wide for what restricts the fold layers: true once the user has
  ## finished typing into it.
  igSetNextItemWidth(round(igCalcTextSize("0".cstring, nil, false, -1).x * float32(chars) +
    2 * igGetStyle().FramePadding.x))
  discard igInputTextWithHint(id.cstring, hint.cstring, cast[cstring](addr buf[0]),
    csize_t(buf.len), 0, nil, nil)
  igIsItemDeactivatedAfterEdit()

proc splitPick(split: FoldSplit; id, mark: string; unit: string; picked: int;
    marks: var Marks): int =
  ## The choice of which class or sector is drawn: -1 for no change, else 0 for all or the
  ## class + 1.
  result = -1
  let now = if split.drawn: split.classLabel(split.pick, unit) else: "All"
  igSetNextItemWidth(round(igCalcTextSize("0".cstring, nil, false, -1).x * 22 +
    2 * igGetStyle().FramePadding.x))
  if igBeginCombo(id.cstring, now.cstring, 0):
    for k in 0 .. split.classes:
      let label = if k == 0: "All" else: split.classLabel(k - 1, unit)
      if igSelectable_Bool((label & "##" & id & $k).cstring, k == picked, 0,
          ImVec2_c(x: 0, y: 0)):
        result = k
      marks.mark(mark & " " & $k)
    igEndCombo()
  marks.mark(mark)

proc drawSplitRows(fu: var FoldUi; st: AppState; marks: var Marks; commands: var seq[Command]) =
  ## The restriction of the fold layers to one offset class or one azimuth sector: the class
  ## edges and the number of sectors typed in boxes, and which class or sector is drawn.
  var s = st.settings
  let unit = st.unitsOf
  if not fu.foldSplitSet or fu.foldSplitFor != (s.map.foldOffsets, s.map.foldSectors):
    fu.foldSplitBufs.offsets.fillText(s.map.foldOffsets)
    fu.foldSplitBufs.sectors.fillText(if s.map.foldSectors > 0: $s.map.foldSectors else: "")
    fu.foldSplitFor = (s.map.foldOffsets, s.map.foldSectors)
    fu.foldSplitSet = true
    fu.foldSplitError = ("", "")
  var changed = false
  igTextUnformatted("Offsets:", nil)
  igSameLine(0, -1)
  if splitBox("##foldoffsets", fu.foldSplitBufs.offsets, "all, or 0, 1000, 2000", 22):
    let text = bufText(fu.foldSplitBufs.offsets)
    let edges = parseEdges(text)
    fu.foldSplitError.offsets = edges.error
    if edges.error.len == 0:
      let good = edgesText(edges.edges)
      if good != s.map.foldOffsets: (s.map.foldOffsets, s.map.foldOffsetClass) = (good, 0)
      changed = true
  marks.mark("map.fold offsets")
  tip(splitTip)
  igSameLine(0, -1)
  igTextUnformatted(unit.cstring, nil)
  if fu.foldSplitError.offsets.len > 0: wrapped(fu.foldSplitError.offsets)
  if s.map.foldOffsets.len > 0:
    igIndent(0)
    igTextUnformatted("Draw:", nil)
    igSameLine(0, -1)
    let edges = parseEdges(s.map.foldOffsets).edges
    let k = splitPick(FoldSplit(kind: spOffset, edges: edges, pick: s.map.foldOffsetClass - 1),
      "##foldoffsetpick", "map.fold offsets pick", unit, s.map.foldOffsetClass, marks)
    tip(splitTip)
    if k >= 0:
      (s.map.foldOffsetClass, changed) = (k, true)
      if k > 0: s.map.foldSector = 0
    igUnindent(0)
  igTextUnformatted("Azimuth sectors:", nil)
  igSameLine(0, -1)
  if splitBox("##foldsectors", fu.foldSplitBufs.sectors, "all", 3):
    let sectors = parseSectors(bufText(fu.foldSplitBufs.sectors))
    fu.foldSplitError.sectors = sectors.error
    if sectors.error.len == 0:
      if sectors.sectors != s.map.foldSectors: (s.map.foldSectors, s.map.foldSector) = (
        sectors.sectors, 0)
      changed = true
  marks.mark("map.fold sectors")
  tip(splitTip)
  if fu.foldSplitError.sectors.len > 0: wrapped(fu.foldSplitError.sectors)
  if s.map.foldSectors >= MinSectors:
    igIndent(0)
    igTextUnformatted("Draw:", nil)
    igSameLine(0, -1)
    let k = splitPick(FoldSplit(kind: spAzimuth, sectors: s.map.foldSectors,
      pick: s.map.foldSector - 1), "##foldsectorpick", "map.fold sectors pick", unit,
      s.map.foldSector, marks)
    tip(splitTip)
    if k >= 0:
      (s.map.foldSector, changed) = (k, true)
      if k > 0: s.map.foldOffsetClass = 0
    igUnindent(0)
  if changed: commands.add Command(kind: ckSettings, settings: s)

func storedKind(st: AppState): FoldKind =
  ## The stored layer wanted: the one ticked, the recorded fold when none is.
  if st.settings.map.foldAny: st.settings.map.foldKindOf else: fkActual

proc foldNow*(fu: FoldUi; st: AppState): ref FoldResult =
  ## The fold map drawn this frame: the stored map when that is on (the last one made
  ## while the next is; its pre-plot is the survey's), else the file follower's.
  if st.settings.map.foldStored and st.storedKind != fkPreplot:
    if mgPreplot in st.settings.map.hiddenGroups: return nil
    return fu.stored.shown
  if fu.fold.showing and st.settings.map.foldAny and
      mgPreplot notin st.settings.map.hiddenGroups:
    fu.fold.shown
  else: nil

proc foldTick(fu: var FoldUi; st: AppState; marks: var Marks; commands: var seq[Command];
    kind: FoldKind) =
  ## The tick of fold layer `kind`, dim with the reason when it cannot be made. Ticking one
  ## layer unticks the others. A stored fold does not need the files; its pre-plot and its
  ## difference need the survey's pre-plot fold, the difference on the stored grid.
  var reason = if st.settings.map.foldStored and kind == fkActual: "" else: st.survey.foldReason
  if reason.len == 0 and kind != fkPreplot:
    reason = if not st.settings.map.foldStored: actualReason(st)
             elif kind == fkDifference: fu.diffWhy
             else: ""
  var s = st.settings
  var on = s.map.foldOn(kind)
  fu.foldLabels[kind] = fu.foldWords(st, kind)
  if kind == fkPreplot: fu.foldLabel = fu.foldLabels[kind]
  igBeginDisabled(reason.len > 0 and not on)
  if igCheckbox((fu.foldLabels[kind] & "###fold" & $ord(kind)).cstring, addr on):
    (s.map.foldLayer, s.map.foldActual, s.map.foldDifference) = (false, false, false)
    case kind
    of fkPreplot: s.map.foldLayer = on
    of fkActual: s.map.foldActual = on
    of fkDifference: s.map.foldDifference = on
    commands.add Command(kind: ckSettings, settings: s)
  igEndDisabled()
  marks.mark(["map.fold", "map.fold actual", "map.fold difference"][ord(kind)])
  # The tip can open its own window on mouse-down. Filtering that window's
  # focus in frames keeps the tick active through release.
  tip(if reason.len > 0: reason else: [foldTip, actualTip, differenceTip][ord(kind)])
  if reason.len > 0 and not on and (kind == fkPreplot or st.survey.foldReason.len == 0):
    igIndent(0)
    wrapped(reason)
    igUnindent(0)

proc drawFoldRow*(fu: var FoldUi; st: AppState; marks: var Marks; commands: var seq[Command]) =
  ## The fold layers' ticks, under the Preplot: the pre-plot fold, the recorded fold and the
  ## difference (one is drawn at a time), each dim with the reason when the survey or the
  ## files cannot give one; the bin sizes and the totals under them once one is ticked.
  ## Stored fold draws the project's bins instead, and does not follow the files.
  var stored = st.settings.map.foldStored
  if igCheckbox("Stored fold###foldstored".cstring, addr stored):
    var turned = st.settings
    turned.map.foldStored = stored
    if stored and not turned.map.foldAny: turned.map.foldActual = true
    commands.add Command(kind: ckSettings, settings: turned)
  marks.mark("map.fold stored")
  tip("The project's stored fold, not a count of the files: the folder, the bin size and " &
    "the azimuth do not change its bins. Pre-plot fold is the survey's; Fold difference is " &
    "that less the stored fold, where both are on one grid.")
  for kind in FoldKind: fu.foldTick(st, marks, commands, kind)
  var s = st.settings
  if s.map.foldAny:
    igIndent(0)
    if not fu.foldBufsSet or fu.foldBufsFor != (s.map.foldAlong, s.map.foldAcross):
      fu.foldBufs.along.fillBox(boxText(s.map.foldAlong))
      fu.foldBufs.across.fillBox(boxText(s.map.foldAcross))
      fu.foldBufsFor = (s.map.foldAlong, s.map.foldAcross)
      fu.foldBufsSet = true
    let unit = st.unitsOf
    var changed = false
    igTextUnformatted("Bin along the receiver lines:", nil)
    igSameLine(0, -1)
    if binBox("##foldalong", fu.foldBufs.along, "natural"):
      let v = boxValue(fu.foldBufs.along)
      if v >= 0: (s.map.foldAlong, changed) = (v, true)
      else: fu.foldBufsSet = false
    marks.mark("map.fold along")
    igSameLine(0, -1)
    igTextUnformatted(unit.cstring, nil)
    igTextUnformatted("Bin across them:", nil)
    igSameLine(0, -1)
    if binBox("##foldacross", fu.foldBufs.across, "natural"):
      let v = boxValue(fu.foldBufs.across)
      if v >= 0: (s.map.foldAcross, changed) = (v, true)
      else: fu.foldBufsSet = false
    marks.mark("map.fold across")
    igSameLine(0, -1)
    igTextUnformatted(unit.cstring, nil)
    if changed: commands.add Command(kind: ckSettings, settings: s)
    fu.drawSplitRows(st, marks, commands)
    if st.settings.map.foldStored:
      if fu.storedSaid.len > 0: wrapped(fu.storedSaid)
    else:
      case fu.fold.status
      of fmReady:
        let r = fu.fold.shown
        wrapped(r[].totalsText(unit))
        marks.mark("map.fold totals")
      of fmFailed, fmImpossible: wrapped(fu.fold.reason)
      of fmComputing:
        if fu.fold.updating:
          # the last map counted stays while the files changed are counted
          wrapped("Updating... " & (if fu.fold.reason.len > 0: fu.fold.reason & " " else: "") &
            fu.fold.shown[].totalsText(unit))
          marks.mark("map.fold totals")
        elif fu.fold.reason.len > 0: wrapped(fu.fold.reason)
      else: discard
    igUnindent(0)

proc follow*(fu: var FoldUi; st: AppState) =
  ## Advances the file and stored fold followers from the current map settings.
  let map = st.settings.map
  let along = if map.foldAlong > 0: map.foldAlong else: NaN
  let across = if map.foldAcross > 0: map.foldAcross else: NaN
  if st.settings.map.foldStored:
    # the stored pre-plot and difference take the survey's pre-plot fold, counted while
    # Stored fold is on so the difference's tick can say beforehand why it is not drawn
    let kind = st.storedKind
    var want = FoldWant(kind: fkPreplot, on: true, maxCells: fu.foldCells)
    if kind == fkPreplot:
      want.split = splitOf(map.foldOffsets, map.foldOffsetClass, map.foldSectors,
        map.foldSector)
    fu.fold.follow(st.jobs, st.survey, want, along, across)
    let r = fu.fold.shown
    let plan = if fu.fold.status == fmReady and not r.isNil and r.kind == fkPreplot and
        not r.split.drawn: r else: nil
    let planWhy = if fu.fold.status in {fmImpossible, fmFailed}: fu.fold.reason else: ""
    fu.diffWhy = if st.mapFold.finished: differenceWhy(st.mapFold.gridOf, plan, planWhy)
                 else: ""
    fu.stored.follow(st.jobs, st.mapFold, true, kind, fu.foldCells, plan, fu.fold.revision,
      planWhy)
    fu.storedSaid =
      if fu.stored.failed.len > 0: fu.stored.failed
      elif fu.stored.why.len > 0: fu.stored.why
      elif kind != fkActual and planWhy.len > 0: planWhy
      else: st.mapFold.status
  else:
    fu.fold.follow(st.jobs, st.survey, fu.foldWant(st), along, across)
    fu.stored.follow(st.jobs, st.mapFold, false, fkActual, fu.foldCells)
    (fu.diffWhy, fu.storedSaid) = ("", "")

func foldStamp(fu: FoldUi; st: AppState): int =
  ## Changes whenever the fold map drawn (`foldNow`) does: a stored map has its own.
  if st.settings.map.foldStored and st.storedKind != fkPreplot: 1_000_000_003 + fu.stored.revision
  else: fu.fold.revision

proc foldFrame*(fu: var FoldUi; gpu: var MapRenderer; st: AppState; area: Bounds;
    perPixel: float64): FoldDraw =
  ## What the fold layer draws for map area `area` at `perPixel` map units a
  ## framebuffer pixel: the level whose blocks are wide enough, uploaded when it
  ## changed, and the block rows the area touches. A stored fold uses its own key,
  ## so it does not reuse a file fold's upload.
  let r = fu.foldNow(st)
  if r.isNil or r.counts.len == 0: return
  let stamp = fu.foldStamp(st)
  if fu.foldGrid.res != r or fu.foldFor != stamp:
    fu.foldGrid = initFoldGrid(r)
    fu.foldFor = stamp
  let factor = fu.foldGrid.factorFor(perPixel, r.maxCells)
  r[].visibleSpans(factor, area, fu.foldSpans)
  let key = stamp * 64 + ord(r.kind) * 8 + factor.countTrailingZeroBits + 1
  let l = fu.foldGrid.level(factor)
  if gpu.foldKey != key:
    gpu.setFoldCells(key, l.cols, l.rows, l.colours)
  let named = gpu.setFoldSpans(fu.foldSpans)
  FoldDraw(on: named.count > 0, key: key, x0: r.x0, y0: r.y0, azimuthDeg: r.azimuthDeg,
    binAlong: r.binAlong, binAcross: r.binAcross, crosslines: r.crosslines,
    inlines: r.inlines, factor: factor, cols: l.cols, rows: l.rows, spans: named.count,
    spansSum: named.sum)

func foldFrameChanged*(fu: FoldUi; st: AppState): bool {.inline.} =
  ## Reports whether the cached grid belongs to a different display revision.
  fu.foldFor != fu.foldStamp(st)

proc drawFoldLegend*(fu: var FoldUi; foldKey: int; st: AppState; pos, size: ImVec2_c;
    scale: tuple[lo, hi: ImVec2_c]; unit: string; ink: MapInk; marks: var Marks) =
  ## The fold's colour bar in the plot's bottom-right corner: 0 to the highest fold, or for
  ## the difference the diverging bar from the most short of the plan to the most more than
  ## planned. Where it would cover the scale bar (`scale`, bottom-left: a narrow window) it
  ## stands above it. A title wider than the plot wraps at the plot's width, so the legend
  ## stays inside the map.
  let r = fu.foldNow(st)
  fu.foldLegend = ""
  if r.isNil or foldKey == 0: return
  let dl = igGetWindowDrawList()
  let diff = r.kind == fkDifference
  let title = r[].layerTitle(unit) &
    (if fu.fold.updating and r == fu.fold.shown: " (updating...)" else: "")
  fu.foldLegend = title
  let top = if diff: $r.maxFold & " short" else: "0"
  let mid = if diff: "0" else: ""
  let high = if diff: $r.maxFold & " more" else: $r.maxFold
  let pad = 6'f32
  let wrapW = max(1'f32, size.x - 20 - 2 * pad) # the plot less the corner gap and the padding
  let ts = igCalcTextSize(title.cstring, nil, false, wrapW)
  let hs = igCalcTextSize(high.cstring, nil, false, -1)
  let barW = if diff: 150'f32 else: 110'f32
  let barH = 10'f32
  let w = max(barW, ts.x) + 2 * pad
  let h = ts.y + barH + hs.y + 2 * pad + 2
  var hi = ImVec2_c(x: pos.x + size.x - 10, y: pos.y + size.y - 10)
  if scale.hi.x > scale.lo.x and hi.x - w < scale.hi.x + 6:
    hi.y = scale.lo.y - 6 # beside it there is no room: above it
  let lo = ImVec2_c(x: hi.x - w, y: hi.y - h)
  ImDrawList_AddRectFilled(dl, lo, hi, u32(withAlpha(ink.background, 210)), 3, 0)
  let c = u32(ink.outline)
  ImDrawList_AddText_FontPtr(dl, igGetFont(), igGetFontSize(),
    ImVec2_c(x: lo.x + pad, y: lo.y + pad), c, title.cstring, nil, wrapW, nil)
  let y0 = lo.y + pad + ts.y + 2
  let steps = 32
  for k in 0 ..< steps:
    let a = lo.x + pad + barW * float32(k) / float32(steps)
    let b = lo.x + pad + barW * float32(k + 1) / float32(steps)
    let t = (float64(k) + 0.5) / float64(steps)
    let col = if diff: diffLegendColour(t) else: legendColour(t)
    ImDrawList_AddRectFilled(dl, ImVec2_c(x: a, y: y0), ImVec2_c(x: b + 0.5, y: y0 + barH),
      u32(col), 0, 0)
  ImDrawList_AddRect(dl, ImVec2_c(x: lo.x + pad, y: y0), ImVec2_c(x: lo.x + pad + barW,
    y: y0 + barH), c, 0, 1, 0)
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: lo.x + pad, y: y0 + barH + 1), c, top.cstring, nil)
  if mid.len > 0:
    let ms = igCalcTextSize(mid.cstring, nil, false, -1)
    ImDrawList_AddText_Vec2(dl, ImVec2_c(x: lo.x + pad + (barW - ms.x) / 2, y: y0 + barH + 1),
      c, mid.cstring, nil)
  ImDrawList_AddText_Vec2(dl, ImVec2_c(x: lo.x + pad + barW - hs.x, y: y0 + barH + 1), c,
    high.cstring, nil)
  marks.markRect("map.fold legend", lo, hi)

func foldBinLine*(fu: FoldUi; drawn: ref FoldResult; bin: int; unit: string): string =
  ## Describes a bin of `drawn`, including any error attached to the stored fold.
  result = drawn[].foldText(bin, unit)
  if drawn == fu.stored.shown: result.add fu.stored.errorText(bin)
