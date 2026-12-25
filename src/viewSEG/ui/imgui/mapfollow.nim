## Follow the core revisions that drive the map's highlight, marks and planned spreads.


import std/options
import ../../core/[mapthin, state]
import ../../gpu/mappoints
import ../../view/maplayers

type
  MapFollow* = object      ## Caches the points drawn by the map and the revisions they follow.
    highlight: MapHighlight
    selectedFor: tuple[selected, survey: int]
      # what `highlight` was made from
    active: array[PointRole, seq[PointRef]]
      # the gather on show's points
    activeAt: array[PointRole, seq[MapPoint]]
      # where they are
    selectedAt: seq[MapPoint]
      # where `highlight.selected` are
    selectedDrawn: seq[MapPoint]
      # of `selectedAt`, those drawn: all, or when there are more than
      # `ThinAbove`, those in `thin`'s area round the view, one a cell
      # (`core/mapthin`)
    thin: ThinArea # where and how `selectedDrawn` was thinned; unset: not thinned
    drawnAll: bool # `selectedDrawn` is all of `selectedAt`
    thinTaken: seq[uint64] # the thinning's bitmap, kept between thinnings
    activeFor: tuple[gather: GatherRef; survey: int]
      # what `active` was made from
    visibleFor: tuple[hidden: seq[MapLayerKey]; groups: set[MapGroup]]
      # the layers and groups hidden when the highlight's places were found
    spreadShown, spreadHovered: PlannedSpread
      # the spreads planned for the record on show and for the shot under the pointer
    spreadFor: tuple[gather: GatherRef; survey, spreads, checked: int; domain: RelationDomain;
      on: bool]
      # what `spreadShown` was found from
    spreadHoverFor: tuple[point, survey, spreads: int; domain: RelationDomain; on: bool]
      # what `spreadHovered` was found from
    marksFor: tuple[shots, survey: int; on: bool; hidden: seq[MapLayerKey];
      groups: set[MapGroup]; filters: set[MapFilter]; qc, breaks, spreads, edits, rules: int;
      gather: GatherRef]
      # what the marked points were found from
    hits: array[MapFilter, FilterHits]
      # what each filter found, as the marks show it
    hitIndex: FilterIndex
      # `hits`' traces as sets
    markSpots: seq[(MapFilter, MarkSpots)]
      # what each filter shown marks, merged by place, and where (`followMarks`)
    nearFound: MarksNear # `markedHere`'s last finding, reset when the marks change
    markCounts: array[MapFilter, tuple[places, glyphs: int]]
      # per filter shown, the places it marks (a thing at each of its
      # points) and the glyphs uploaded for them (one a place)
    marked: seq[seq[MapPoint]]
      # the marked points: the sources with a file in the folder listed
    marksRev: int
    highlightRev: int
    drawnHover, drawnPlotHover: seq[PointRef]
      # the map's own hover and the plot's hovered trace's points the GPU's
      # highlight holds
    drawnHidden: bool # the highlight was hidden when it was last made

func selectedCount*(mf: MapFollow): int {.inline.} =
  ## Returns the number of selected points in the highlight after thinning.
  mf.selectedDrawn.len

func markCounts*(mf: MapFollow; f: MapFilter): tuple[places, glyphs: int] {.inline.} =
  ## Returns the number of places and uploaded glyphs for filter `f`.
  mf.markCounts[f]

func activeMarked*(mf: MapFollow): lent array[PointRole, seq[PointRef]] {.inline.} =
  ## Borrows the highlighted points of the gather on show, grouped by role.
  mf.active

func spreadShown*(mf: MapFollow): lent PlannedSpread {.inline.} =
  ## Borrows the cached planned spread of the gather on show.
  mf.spreadShown

func spreadHovered*(mf: MapFollow): lent PlannedSpread {.inline.} =
  ## Borrows the cached planned spread of the point under the pointer.
  mf.spreadHovered

func highlightRev*(mf: MapFollow): int {.inline.} =
  ## Returns the revision of the highlight sent to the renderer.
  mf.highlightRev

func marksRev*(mf: MapFollow): int {.inline.} =
  ## Returns the revision of the marks sent to the renderer.
  mf.marksRev

func hits*(mf: MapFollow): lent array[MapFilter, FilterHits] {.inline.} =
  ## Borrows the filter hits used by the strip to label its controls.
  mf.hits

proc refreshHits*(mf: var MapFollow; st: AppState) {.inline.} =
  ## Reads filter hits for the strip before any plot or mark rendering.
  mf.hits = st.filterHits

func filterLines*(mf: MapFollow; st: AppState; point: PointRef): seq[string] {.inline.} =
  ## Returns the filter descriptions of `point` from the cached hits and trace index.
  st.filterLines(point, mf.hits, mf.hitIndex)

proc markedHere*(mf: var MapFollow; at: MapPoint;
    reach: proc (f: MapFilter): float64 {.noSideEffect.}): seq[(MapFilter, int)] {.inline.} =
  ## Counts each filter's marks at `at`, reusing the last spot lookup when possible.
  mf.nearFound.markedHere(mf.markSpots, at, reach)

func nearestMark*(mf: MapFollow): Option[MapPoint] {.inline.} =
  ## Returns the place of the nearest mark `markedHere` found under the pointer.
  mf.nearFound.nearestMark

func shownAt(st: AppState; p: PointRef): MapPoint =
  ## Where point `p` is drawn: NaN (not drawn) while its layer or its
  ## layer's group is hidden, so the highlight of a hidden layer is hidden
  ## too.
  let i = st.survey.find(p.layer)
  if i >= 0 and st.layerShown(st.survey.layers[i], p.role): st.positionOf(p)
  else: mapPoint(NaN, NaN)

proc addShownAt(dst: var seq[MapPoint]; st: AppState; points: openArray[PointRef]) =
  ## `shownAt` of each of `points`, its layer looked up once for a run of
  ## points of one layer (a box of half a million points looked each up
  ## twice).
  dst.setLen 0
  if dst.capacity < points.len: dst = newSeqOfCap[MapPoint](points.len)
  var last = (NoSurveyLayer, -1)
  var shown: array[PointRole, bool]
  for p in points:
    if p.layer != last[0]:
      last = (p.layer, st.survey.find(p.layer))
      if last[1] >= 0:
        for r in PointRole: shown[r] = st.layerShown(st.survey.layers[last[1]], r)
    let i = last[1]
    if i >= 0 and shown[p.role] and p.point in 0 ..< st.survey.layers[i].points[p.role].len:
      let ix = addr st.survey.layers[i].points[p.role].index
      dst.add mapPoint(ix[].x(p.point), ix[].y(p.point))
    else: dst.add mapPoint(NaN, NaN)

const ThinAbove = 50_000
  ## more selected points than this are drawn one a cell of about a pixel
  ## and a half: half a million highlighted discs took llvmpipe 100-250 ms a
  ## drawing

proc followHighlight*(mf: var MapFollow; gpu: var MapRenderer; st: AppState; view: MapView;
    hidden: bool; hover: seq[PointRef]) =
  ## The highlighted points on the GPU: the gather on show's, the
  ## selection's, the plot's hovered trace's and the map's own hover, each
  ## found again (with where they are) only when what it comes from changes,
  ## so a hover finds its own few points alone; uploaded when one changed.
  ## Points of a hidden layer are not drawn. `view`: the view drawn this
  ## frame.
  let visible = (st.map.hidden, st.settings.map.hiddenGroups)
  var changed = mf.highlightRev == 0 or hidden != mf.drawnHidden or visible != mf.visibleFor
  if visible != mf.visibleFor:
    mf.visibleFor = visible
    mf.selectedFor = (-1, -1) # where the points are drawn, found again
    mf.activeFor.survey = -1
  let selected = (st.selection.selectedRevision, st.survey.revision)
  if selected != mf.selectedFor:
    mf.highlight = st.highlightOf
    mf.selectedAt.addShownAt(st, mf.highlight.selected)
    mf.selectedFor = selected
    mf.thin = ThinArea() # thinned again below
    mf.drawnAll = false
    changed = true
  # Many points selected: those round the view drawn about one a pixel and
  # a half at this scale, thinned again when the view leaves that area or
  # its scale changes by half or more (one pass over the points and a
  # bitmap of the area's cells: a few milliseconds for 842 000 points).
  if mf.selectedAt.len > ThinAbove and view.isSet:
    if not mf.thin.thinFits(view):
      let b = st.survey.bounds
      mf.thin = thinArea(view, if b.isEmpty: mapPoint(0, 0) else: mapPoint(b.minX, b.minY))
      mf.selectedDrawn.thinned(mf.selectedAt, mf.thin, mf.thinTaken)
      mf.drawnAll = false
      changed = true
  elif not mf.drawnAll:
    mf.selectedDrawn = mf.selectedAt
    mf.thin = ThinArea()
    mf.drawnAll = true
    changed = true
  let active = (st.selection.activeGather, st.survey.revision)
  if active != mf.activeFor:
    mf.active = st.activePoints
    for r in PointRole:
      mf.activeAt[r].setLen 0
      for p in mf.active[r]: mf.activeAt[r].add st.shownAt(p)
    mf.activeFor = active
    changed = true
  if st.selection.hoverAt != mf.drawnPlotHover:
    mf.drawnPlotHover = st.selection.hoverAt
    changed = true
  if hover != mf.drawnHover:
    mf.drawnHover = hover
    changed = true
  if changed:
    var hovered: seq[MapPoint]
    for p in mf.drawnPlotHover: hovered.add st.shownAt(p)
    for p in hover: hovered.add st.positionOf(p)
    let b = st.survey.bounds
    let origin = if b.isEmpty: mapPoint(0, 0) else: mapPoint(b.minX, b.minY)
    if hidden:
      var none: array[PointRole, seq[MapPoint]]
      gpu.setHighlight(origin, none, [], [])
    else: gpu.setHighlight(origin, mf.activeAt, mf.selectedDrawn, hovered)
    mf.drawnHidden = hidden
    inc mf.highlightRev

proc followMarks*(mf: var MapFollow; gpu: var MapRenderer; st: AppState) =
  ## The marked points on the GPU: the survey's sources whose record is in a
  ## file of the folder listed (while the Recorded group and its tick are
  ## on, and the source's layer is drawn), then what each filter shown
  ## found (`filterHits`, in `MapFilter`'s order); found again and uploaded
  ## only when what they come from changes.
  let on = st.settings.map.folderShots and mgRecorded notin st.settings.map.hiddenGroups
  let k = st.findPanel(MainPanel)
  let edits = if k >= 0: st.editsOf(k).revision else: 0
  let now = (st.shots.revision, st.survey.revision, on, st.map.hidden,
    st.settings.map.hiddenGroups, st.settings.map.filters, st.recordQc.revision,
    st.breakFilterRevision, st.spreads.revision, edits, st.rulesRevision,
    st.selection.activeGather)
  if now == mf.marksFor and mf.marksRev > 0: return
  mf.marksFor = now
  mf.marked.setLen 1
  mf.marked[0].setLen 0
  if on:
    for p in st.shots.pointRefs: mf.marked[0].add st.shownAt(p)
  mf.hits = st.filterHits
  mf.hitIndex = filterIndex(mf.hits)
  mf.markSpots.setLen 0
  mf.nearFound = MarksNear()
  reset mf.markCounts
  for f in MapFilter:
    if f in st.settings.map.filters:
      # one glyph a place, however many things it marks there (a station
      # with 5 000 dead traces: one mark, its count in the hover)
      let places = st.filterPlaces(f, mf.hits[f])
      let spots = markSpots(places)
      mf.marked.add spots.positions
      mf.markCounts[f] = (places.len, spots.spots.len)
      mf.markSpots.add (f, spots)
  let b = st.survey.bounds
  gpu.setMarks(if b.isEmpty: mapPoint(0, 0) else: mapPoint(b.minX, b.minY), mf.marked)
  inc mf.marksRev

proc followSpreads*(mf: var MapFollow; st: AppState; hover: seq[PointRef]) =
  ## The spreads planned for the record on show and for the shot under the
  ## pointer (a source; in a file of receiver gathers, a receiver), found
  ## again only when what they come from changes.
  let on = st.settings.map.templateBox
  let domain = st.shownDomain
  let shown = (st.selection.activeGather, st.survey.revision, st.spreads.revision,
    st.recordQc.revision, domain, on)
  if shown != mf.spreadFor:
    mf.spreadFor = shown
    mf.spreadShown = if on: st.shownSpread else: PlannedSpread()
  let role = if domain == rdSource: prSource else: prReceiver
  var at = PointRef()
  var point = -1
  for p in hover:
    if point < 0 and p.role == role: (point, at) = (p.key, p)
  let hovered = (point, st.survey.revision, st.spreads.revision, domain, on)
  if hovered != mf.spreadHoverFor:
    mf.spreadHoverFor = hovered
    mf.spreadHovered = if on and point >= 0: st.spreadAt(at) else: PlannedSpread()
