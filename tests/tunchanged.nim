## A loaded file is never changed: every fixture (the survey and each of its
## planted defects, the SPS files, the six SEG-D records, the pilot,
## parseSEG's demo files, and two damaged files) is opened, joined with the
## survey's S and R files and the X file for the seismic format, shown gather by
## gather, zoomed, panned, box-zoomed, sent back, given every display gain,
## reversed polarity and other header rows, given an edited panel (traces
## killed and reversed, one change undone; the panel then sorted with them,
## and the edits cleared after, so that the second round starts with none),
## linked to the map (a trace hovered, the points it was recorded at hovered
## and their record shown), read by the Headers window (the record's
## headers, two traces' header fields and samples, as recorded and as
## displayed), sorted by each sort button and by keys of the
## user's own, read to the newest tile, closed, and then opened again from
## the index cache. Each file's bytes and modification time are then as they
## were, and its folder holds the same files, of the same sizes, and nothing
## else. The join is in memory. The survey's SEG-Y files and two SEG-D records
## join in each round.
##
## Seen to fail: with the open job marking the seismic file used instead of
## its index cache (`setLastModificationTime(path, ...)` in `openWork`), the
## second round found the modification times of the files moved. Under
## load it failed now and then ("joined 19", "never closed") while every
## file was closed: a wait for "no job active" met between the open job's
## end and the frame that takes its file, so the next file was opened
## beside it and worked as the first (`settle` looks twice now; 8 of 48
## runs, six at once, failed before, none after).
## With both X files in one request, the first join was refused and
## `survey-clean.sgy: the join never ended` failed.
## Using the SEG-Y X file for both formats reduced the join count to 18.

import std/[algorithm, os, strutils, times]
import parseSEG
import viewSEG/core/state
import utils/[fixtures, waiting, tilefixtures]

type Snapshot = tuple[bytes: string; time: Time]

proc snapshot(path: string): Snapshot = (readFile(path), getLastModificationTime(path))

proc listing(dir: string): seq[(string, int64)] =
  ## The files directly in `dir`, with their sizes, by name.
  for kind, path in walkDir(dir):
    if kind == pcFile: result.add (path.extractFilename, getFileSize(path))
  result.sort()

proc main(st: AppState): lent Panel = st.panel(MainPanel)

proc answered(st: AppState): bool =
  ## Nothing more to read for the view on screen: its tile came, or the
  ## panel has nothing to read.
  let p = st.main
  p.pending.isEmpty or (st.tiles(0).len > 0 and st.tiles(0).lastTile.request == p.pending)

proc view(st: var AppState; v: Viewport; remember = false) =
  st.apply Command(kind: ckView, panel: MainPanel, view: v, remember: remember)

proc display(st: var AppState; d: DisplaySettings) =
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)

var driven, tiled, sorted, edited, joined = 0
  # gathers worked with; of them, the ones with samples to show; sorted panels
  # read; edited panels read

proc drive(st: var AppState) =
  ## What a user does with a record in the plot, through the commands the
  ## plot window issues.
  let lay = st.main.layout
  let lim = limitsOf(lay)
  var v = fitAll(lay, 640, 480)
  st.view(v)
  doAssert st.settle(st.answered)
  inc driven
  if lay.traces > 0 and lay.samples > 0:
    doAssert st.tiles(0).len > 0, "nothing read"
    inc tiled
  v = v.zoomed(3, v.centre, BothAxes, lim)
  st.view(v, remember = true)
  v = v.stepped(0.3, 0.2, lim)
  st.view(v, remember = true)
  v = v.boxed(DataPoint(x: v.traces.lo, tMs: v.timeMs.lo), v.centre, BothAxes, lim)
  st.view(v, remember = true)
  st.apply Command(kind: ckBack, panel: MainPanel)
  var d = st.main.layers[0].display
  for g in DisplayGain:
    d.gain = g
    st.display(d)
  d.normScope = perPanel
  d.gain = dgNormalized
  st.display(d)
  d.timeGain = tgPower
  d.gain = dgExponential
  st.display(d)
  d = d.withGainDb(9)
  d.gain = dgAuto
  st.display(d)
  st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
  doAssert st.settle(st.answered)
  st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: false)
  st.apply Command(kind: ckHeader, panel: MainPanel, header: HeaderChoice(auto: false,
    fields: @[hfRecord, hfChannel, hfOffset]))
  st.view(fitAll(lay, 640, 480), remember = true)
  doAssert st.settle(st.answered)
  st.apply Command(kind: ckHeader, panel: MainPanel, header: HeaderChoice(auto: true))
  # edits: the first trace killed, the last and a middle one reversed, the
  # last put back, and that undone
  let s = st.sessions[0]
  let g = s.gathers[st.main.layers[0].source.gather].traces
  if g.len > 0:
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled, edited: @[s.base + g.a],
      on: true)
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed,
      edited: @[s.base + g.b, s.base + (g.a + g.b) div 2], on: true)
    st.apply Command(kind: ckEdit, panel: MainPanel, edit: teReversed,
      edited: @[s.base + g.b], on: false)
    st.apply Command(kind: ckUndoEdit, panel: MainPanel)
    doAssert st.settle(st.answered)
    if lay.traces > 0 and lay.samples > 0: inc edited
    # linked to the map: the first trace hovered, then the points it was
    # recorded at, and their record (the one on show: nothing changes)
    st.apply Command(kind: ckHover, trace: s.base + g.a)
    let at = st.selection.hoverAt
    st.apply Command(kind: ckHoverPoints, points: at)
    if at.len > 0: st.apply Command(kind: ckShowPoints, points: at)
    st.apply Command(kind: ckHover, trace: -1)
    st.apply Command(kind: ckHoverPoints, points: @[])
    # the Headers window: the record's headers, two traces' header fields
    # and samples, as recorded, then as displayed (with the edits)
    st.apply Command(kind: ckSelect, traces: @[s.base + g.a, s.base + g.b], mode: smReplace)
    st.apply Command(kind: ckInspect, inspect: {ipRecord, ipTraceHeaders, ipTraceSamples})
    doAssert st.settle(not st.inspection.waiting and st.inspection.answer.traces.len > 0)
    for displayed in [true, false]:
      var settings = st.settings
      settings.headers.asDisplayed = displayed
      st.apply Command(kind: ckSettings, settings: settings)
      doAssert st.settle(not st.inspection.waiting)
    st.apply Command(kind: ckInspect, inspect: {})
    st.apply Command(kind: ckClearSelection)
  # every sort button, keys of the user's own, then the file's order; each
  # sorted panel read to its newest tile
  var orders: seq[seq[SortKey]]
  for s in SortPresets: orders.add s.keys
  orders.add @[SortKey(field: hfOffset, descending: true), SortKey(field: hfChannel)]
  orders.add @[]
  for order in orders:
    st.apply Command(kind: ckSort, panel: MainPanel, order: order)
    doAssert st.settle(st.answered)
    if lay.traces > 0 and lay.samples > 0: inc sorted
  st.apply Command(kind: ckClearEdits, panel: MainPanel)
  doAssert st.settle(st.answered)

proc showAll(st: var AppState; path: string; segySurvey, segdSurvey: seq[JoinFile]) =
  # Opens `path`, joins it with the survey for its format, shows and works
  # with each of its gathers, then closes it.
  let name = path.extractFilename
  st.apply Command(kind: ckOpen, paths: @[path])
  doAssert st.settle(st.jobs.active.len == 0), "the open of " & name & " never ended"
  if st.sessions.len == 0: return # not a seismic file: said in the log
  let s = st.sessions[0]
  if s.file.hasKeys:
    let before = st.joinReport.serial
    let survey = if s.file.kind == skSegd: segdSurvey else: segySurvey
    st.apply Command(kind: ckJoin, joinFile: s.id, joinFiles: survey)
    doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob),
      name & ": the join never ended"
    if st.joinReport.outcome == joJoined and st.joinReport.heldAtJoin == 0: inc joined
  for g in 0 ..< s.gathers.len:
    if g > 0: st.apply Command(kind: ckGather, panel: MainPanel, gather: g)
    doAssert st.settle(st.main.laidOut), name & ": gather " & $g & " never laid out"
    st.drive()
  st.apply Command(kind: ckClose, file: s.id)
  doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0),
    name & " never closed"
  doAssert st.jobs.held(s.path) == 0

proc main*() =

  withFixtures fx:
    var files: seq[string]
    for d in PlantedDefect:
      files.add fx.surveySegy(d)
    let sps = fx.surveySps()
    files.add [sps.s, sps.r, sps.x]
    files.add [fx.twoSetSegd(), fx.threeComponentSegd(), fx.mixedOrderSegd(), fx.stationsSegd(),
      fx.recordOnlySegd(), fx.areasSegd(), fx.pilotSegy()]
    let relation = fx.segdRelation()
    files.add relation
    let points = @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps)]
    let segySurvey = points & @[JoinFile(path: sps.x, kind: jkSps)]
    let segdSurvey = points & @[JoinFile(path: relation, kind: jkSps)]
    for name in demoFileNames:
      files.add fx.demoFile(name)
    let cut = fx.dir / "cut.sgy"
    writeFile(cut, readFile(fx.surveySegy())[0 ..< SurveyTraces div 2 * (240 + 4 * Samples)])
    let stub = fx.dir / "stub.sgd"
    writeFile(stub, readFile(fx.twoSetSegd())[0 ..< 2000])
    files.add [cut, stub]
    # Modification times are compared exactly: give every file one well in the
    # past, so that a write within this second would show.
    let past = getTime() - initDuration(hours = 1)
    for f in files:
      setLastModificationTime(f, past)
    var before: seq[Snapshot]
    for f in files:
      before.add snapshot(f)
    let folder = listing(fx.dir)
    let cache = fx.dir / "cache" / "index" # a folder of its own: not in the listing
    var st = initAppState(indexCache = cache)
    for round in 1 .. 2: # the second opens from the index cache
      for f in files:
        st.showAll(f, segySurvey, segdSurvey)
      for i, f in files:
        let now = snapshot(f)
        doAssert now.bytes == before[i].bytes, "round " & $round & ": " & f.extractFilename &
          " was written"
        doAssert now.time == before[i].time, "round " & $round & ": the modification time of " &
          f.extractFilename & " moved"
      doAssert listing(fx.dir) == folder, "round " & $round & ": the folder changed: " &
        $listing(fx.dir)
    var cached = 0
    for e in st.log:
      if "(index from the cache)" in e.text: inc cached
    doAssert cached > 0, "the second round read no index cache"
    echo "tunchanged: ", files.len, " files, ", driven, " gathers worked with, ", tiled,
      " of them read, ", sorted, " sorted panels read, ", edited, " edited panels read, ", joined,
      " files joined"
    doAssert joined == 2 * (PlantedDefect.high.ord + 1 + 1 + 2), "the survey's SEG-Y files " &
      "(and the one cut short) and two SEG-D records join in each round: " & $joined
    doAssert tiled >= 2 * (PlantedDefect.high.ord + 1) * Shots, $tiled
    doAssert sorted == tiled * (SortPresets.len + 2), $sorted
    doAssert edited == tiled, $edited
    st.shutdown()

when isMainModule:
  main()
