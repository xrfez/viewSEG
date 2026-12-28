## The seismic panels' views, above `base`, which it imports.
##
## A panel's tiles are asked of its reader when its view, its samples or its order change
## (`requestView`, `refetch`, `resample`, `reorder`), with the effective edits it was drawn
## with kept (`keepEffectiveOf`), and the pages around its record when what they show
## changed (`refreshAround`). A panel and an open file are found by id (`panel`, `session`),
## which raise `KeyError` when there is none. The same flow updates hidden traces
## (`followHidden`), records tile read times (`timeRead`), sets Fixed and Float gain levels
## (`settleGain`) and reports physical unit conversions (`noteScales`). It holds or releases
## the FFT cursor (`holdCursor`) and steps the selection in display order, scrolling the plot
## as needed (`stepTrace`). It resolves a panel's choice to restore a geophone's low
## frequencies (`geophoneRun`, `geophoneShown`, `geophoneTally`,
## `geophoneCounts`, `restoredInPlot`) and asks again when what
## it is made with changes (`followGeophone`).

import std/[hashes, importutils, math, sequtils, sets, tables, times]
import parseSEG
from processSEG/qc/breakline import fillGaps
import ../[appstate, breaknorm, command, correlateread, edits, firstbreaks, geophonefix, inbox, log,
  mapstate, panels, pathlist, reader, references, selection, session, settings, stationmoves, tiles,
  tracerules, zoom]
import ../app/messagefile
from ../reads/files import chosenReference, editsAt, effectiveKey, hiddenOf, keyOf, shownTraces,
  traceRules
from ../reads/helpers import usable
from ../reads/panels import findSpectrum, gatherKind, shownBreaks, slowDrive, sorting,
  viewOfPanel
from ../reads/settings import sensors
import base

privateAccess(AppState)
privateAccess(BreakView)
privateAccess(AroundCache)

proc resample*(state: var AppState; k: int; relevel = false; readAhead = true)
  ## Asks again for `panels[k]`'s view: what its samples hold has changed
  ## (the polarity, an edit, the filters). The tiles from before are drawn
  ## until the first one after the change comes (`drainInbox`), so the plot
  ## never goes blank; with `relevel`, that tile sets the panel's level
  ## again; without `readAhead`, the view alone is asked for.


proc keepEffectiveOf*(state: var AppState; k, i: int; traces: Slice[int]) =
  ## Makes the effective edits (the file's own with the project's rules) of the gather
  ## `traces` of `sessions[i]` that `panels[k]` shows, in one pass, and keeps them for the
  ## panel, unless those kept are of the same session, gather, keys, rules and edits: then
  ## nothing is made or copied.
  let key = state.effectiveKey(i, traces)
  let id = int(state.panels[k].id)
  if id in state.effective and state.effective[id].valid and state.effective[id].key == key:
    return
  let s = state.sessions[i]
  state.effective[id] = EffectiveCache(valid: true, key: key,
    data: state.traceRules.effectiveEdits(s.filePtr[], state.editsAt(s.path), traces))


proc effectiveFor(state: var AppState; k, i: int; traces: Slice[int]): EffectiveEdits =
  ## A copy of the effective edits of that gather (`keepEffectiveOf`), for a read's request.
  state.keepEffectiveOf(k, i, traces)
  state.effective[int(state.panels[k].id)].data


proc missing(what: string) {.noinline, noreturn.} =
  raise newException(KeyError, what)


func panel*(state: AppState; id: PanelId): lent Panel =
  ## Panel `id`. Raises `KeyError` when there is none.
  let i = state.findPanel(id)
  if i < 0: missing($id & " does not exist")
  state.panels[i]


func session*(state: AppState; id: SessionId): lent Session =
  ## Open file `id`. Raises `KeyError` when it is not open.
  let i = state.findSession(id)
  if i < 0: missing($id & " is not open")
  state.sessions[i]


proc refreshAround*(state: var AppState; k: int): bool
  ## Keeps the windows of record panel `panels[k]` for the scope "each trace, around the first
  ## break" (`core/breaknorm`) up to date with the model its overlay would show
  ## (`shownBreaks`): the centre of each trace is the model's time where the overlay draws
  ## its bar (header alignment added), else interpolated from near neighbours in the order
  ## shown. Made again only when the result, the model, the record or the order changed;
  ## true then, so the caller asks the reader again. `Panel.around` says what it found.


proc aroundSpecOf*(state: var AppState; k: int): AroundSpec =
  ## What the reader and the inspector scale the traces of panel `panels[k]` on: the windows
  ## around their expected first breaks, when its display asks for them and the model gives
  ## some; empty otherwise.
  template p: untyped = state.panels[k]
  if p.layers.len == 0 or not p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0])):
    return
  discard state.refreshAround(k)
  let d = p.layers[0].display
  for c in state.arounds:
    if c.panel == p.id and c.info.mode == amOn:
      result = AroundSpec(entries: c.entries, t0Ms: p.layout.t0Ms, beforeMs: d.normBeforeMs,
        afterMs: d.normAfterMs, stat: d.normStat, percentile: d.clipPercentile)


proc aroundSigOf*(state: var AppState; k: int): int =
  ## What the windows of panel `panels[k]` are of (0 when it has none): changes with the model.
  template p: untyped = state.panels[k]
  if p.layers.len == 0 or not p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0])):
    return 0
  discard state.refreshAround(k)
  for c in state.arounds:
    if c.panel == p.id and c.info.mode == amOn: result = c.sig


func resolvedGeophone(state: AppState; p: Panel): GeophoneRun =
  # The low-end choice of `p`'s layer 0 with the layout as it stands, an empty one too.
  if p.layers.len > 0:
    result = p.layers[0].processing.geophone.resolve(state.sensors,
      state.refs.lowestOf(state.chosenReference, state.refsLoaded),
      if p.layout.noInterval: 0.0 else: p.layout.dtMs)


func tracesKnown(p: Panel): bool =
  # Whether the reader has said what traces `p` shows, and in which order.
  p.laidOut and (p.layout.traces == 0 or p.shown.len > 0)


func geophoneRun*(state: AppState; p: Panel): GeophoneRun =
  ## The low-end choice of `p`'s layer 0 with the constants and the reference in effect,
  ## whether the plot is shown raw or not; the default, which does not run, without a layer.
  ## It `waits` until the reader has said what traces `p` shows and in which order.
  result = state.resolvedGeophone(p)
  if p.layers.len > 0 and not p.tracesKnown: result = result.pending


func geophoneShown*(state: AppState; p: Panel): GeophoneRun =
  ## What `p`'s samples are restored with now: nothing while the choice is off or cannot run,
  ## the plot is shown raw or its layout is not known. It does not wait for the order of the
  ## traces: the reader is asked for the view before that comes.
  if p.layers.len > 0 and not p.layers[0].processing.raw:
    let run = state.resolvedGeophone(p)
    if run.runs: result = run


func geophoneTally*(state: AppState; p: Panel; run: GeophoneRun): GeophoneTally =
  ## What `run` does with the traces `p` shows (by their headers: a killed trace counts as
  ## its headers say). Looks at the keys held of every trace shown; none is counted before
  ## their order is known.
  if p.layers.len > 0:
    let i = state.findSession(p.layers[0].source.file)
    if i >= 0:
      # the keys held in memory: nothing is read here, on the UI thread
      let f = state.sessions[i].filePtr
      if f[].hasKeys:
        for t in p.shown: result.add(run, f[].index.keys[t])


func geophoneCounts*(state: AppState; p: Panel; run: GeophoneRun): GeophoneCounts =
  ## How many of the traces `p` shows `run` restores, and how many it leaves for each reason
  ## (`geophoneTally`).
  state.geophoneTally(p, run).counts


func restoredInPlot*(state: AppState; path: string; trace: int): bool =
  ## Whether a plot of the file at `path` has the choice running, not shown raw, and trace
  ## `trace` (from 1) of the file fits it, be it among the traces shown now or not.
  result = false
  for p in state.panels:
    if p.layers.len > 0 and p.layers[0].processing.geophone.on:
      let i = state.findSession(p.layers[0].source.file)
      if i >= 0 and state.sessions[i].path == path:
        let f = state.sessions[i].filePtr
        let run = state.geophoneShown(p)
        if f[].hasKeys and trace in 1 .. f[].index.keys.len:
          if run.fitOf(f[].index.keys[trace - 1]) == gfRestored: result = true


proc requestView*(state: var AppState; k: int; readAhead = true) =
  ## Asks `panels[k]`'s reader for its view, unless the request sent last
  ## already covers it. On a slow drive (`slowDrive`) it reads further
  ## ahead, in larger reads. Without `readAhead`, and while the filters
  ## change one after another (`filterRun`), the view alone: each change
  ## filters what is on screen, a quarter of the work, and the read-ahead
  ## comes back with the next view.
  template p: untyped = state.panels[k]
  if p.layers.len == 0 or p.layout.traces == 0 or state.readers[k].isNil: return
  let slow = state.slowDrive(p.id)
  let sliding = not readAhead or (p.filterRun > 0 and p.requestGen == p.filterGen)
  let (ahead, kept, most) = if sliding: (0.0, 0.0, MaxAheadValues)
                            elif slow: (SlowReadAhead, SlowKeepAhead, SlowMaxAheadValues)
                            else: (ReadAhead, KeepAhead, MaxAheadValues)
  let flow = p.layers[0].displayPipeline(state.gatherKind(p.layers[0]))
  let filters = p.layers[0].processing.filterPipeline(p.layout)
  let geophone = state.geophoneShown(p)
  var reversed, killed, excluded: seq[int]
  var own: seq[FilterEntry]
  var shifts: seq[ShiftEntry]
  let (i, traces) = state.shownTraces(k)
  if i >= 0 and state.keyOf(state.sessions[i].path) in state.edits:
    template e: untyped = state.edits[state.keyOf(state.sessions[i].path)]
    reversed = e.listIn(teReversed, traces)
    killed = e.listIn(teKilled, traces)
    excluded = e.listIn(teExcluded, traces)
    own = e.plotFiltersIn(traces)
    shifts = e.shiftsIn(traces)
  let ownHz = (i >= 0 and state.keyOf(state.sessions[i].path) in state.edits and
    state.edits[state.keyOf(state.sessions[i].path)].ownNeedsWhole(traces)) or
    state.traceRules.anyFilter # (whole traces whatever a rule reaches)
  let shiftExtra = if i < 0 or state.keyOf(state.sessions[i].path) notin state.edits: 0
                   else: state.edits[state.keyOf(state.sessions[i].path)].shiftMargin(
                     traces, p.layout.dtMs)
  # While it filters, whole traces: a filter's margin grows as its ramp
  # narrows, and the samples the reader holds must still be enough after
  # a slider has moved, so that it filters them again without a read. The
  # filters' own margin is not worked out here: whole traces hold it, and
  # working it out takes processSEG long for narrow notches (seconds for a
  # few with many harmonics), on this thread, at every view. A trace's own
  # frequency filter asks for the same, so its edges are outside the window.
  # A time shift of k samples needs k more on each side (the move is one
  # way, and the margin is on both), added to the margin already asked for:
  # the shift runs before the display flow, which still needs its own margin
  # of the shifted samples, so the two add. An own filter does not combine
  # a margin here; it asks for the whole trace, as the plot's filters do.
  # Normalized for each trace takes its level from the whole trace, so a
  # zoom does not change it: whole traces here too. Restoring the low end reaches seconds
  # to each side, and takes a line fitted to what it is given off the trace.
  let wholeTraces = filters.len > 0 or ownHz or geophone.runs or
    p.layers[0].normalizesWhole(state.gatherKind(p.layers[0]))
  let base = if wholeTraces:
               max(displayMargin(flow, p.layout.dtMs), p.layout.samples)
             else: displayMargin(flow, p.layout.dtMs)
  let margin = if shiftExtra <= 0: base
               elif base > high(int) - shiftExtra: high(int)
               else: base + shiftExtra
  let wiggles = p.layers[0].display.drawsWiggles
  if p.pending.gen == p.requestGen:
    # Enough on hand on every side: nothing to ask. The view itself on hand,
    # or on its way: the read-ahead is filled again once the request sent is
    # answered, so a key held down does not start a read every few frames
    # and finish none.
    if p.pending.covers(p.layout, p.view, margin, wiggles, keep = kept, readAhead = ahead,
        maxValues = most): return
    if p.pending.covers(p.layout, p.view, margin, wiggles) and
        not state.tiles[k].anyIt(it.request.gen == p.pending.gen):
      return
  var req = requestFor(p.layout, p.view, margin, readAhead = ahead, wiggles = wiggles,
    maxValues = most)
  if req.isEmpty: return
  inc p.requestGen
  req.gen = p.requestGen
  p.pending = req
  p.geophone = geophone
  # The record's level is taken over all of the record (`basis`), whatever
  # the view later: its first request when that is all of it (a tile of it
  # gives the level), else every trace or every few, a few reads
  # (`recordRequest`): the reader works it out once the view is drawn, and
  # its first tile stands in meanwhile. The reader keeps those samples.
  let first = p.basis.isEmpty
  if first: p.basis = if req.wholeRecord(p.layout): req else: p.recordRequest(margin)
  if i >= 0 and state.traceRules.len > 0 and state.sessions[i].filePtr != nil:
    # the file's own edits with the project's rules (`tracerules`), made once for the gather
    let ruled = state.effectiveFor(k, i, traces)
    (reversed, killed, excluded, own) = (ruled.reversed, ruled.killed, ruled.excluded, ruled.own)
  let around = state.aroundSpecOf(k)
  let asked = ReaderRequest(read: req, fields: p.shownFields, flow: flow, around: around,
    filters: filters, geophone: geophone, filterAux: p.layers[0].processing.aux,
    flowAux: p.layers[0].flowReachesAux(state.gatherKind(p.layers[0])),
    clipPercentile: p.layers[0].display.clipPercentile, reversed: reversed, killed: killed,
    excluded: excluded, own: own, shifts: shifts,
    raw: state.settings.carriesRaw, scales: state.settings.amplitudeIn != aiCounts,
    chunkTraces: if slow: SlowChunkTraces else: 0,
    basis: first and req.sameReach(p.basis))
  if p.relevel and not p.levelAsked and not req.sameReach(p.basis):
    var whole = asked
    whole.read = p.basis
    (whole.read.gen, whole.read.margin, whole.read.envelope) = (req.gen, req.margin, false)
    whole.fields.setLen 0
    (whole.raw, whole.scales, whole.basis) = (false, false, false)
    whole.around = AroundSpec() # the level is not a window's
    state.readers[k].askLevel(whole)
    p.levelAsked = true
  state.readers[k].request asked


proc remember*(state: var AppState; k: int) =
  ## Keeps `panels[k]`'s view for back, unless it is the one kept last or
  ## the panel shows nothing yet.
  template p: untyped = state.panels[k]
  if p.laidOut and p.view.traces.width > 0 and
      (p.back.len == 0 or not p.back[^1].sameSpans(p.view)):
    p.back.add p.view
    if p.back.len > MaxBack: p.back.delete(0)


proc refetch*(state: var AppState; k: int; keepTiles: bool) =
  ## Drops the request sent last and asks again for `panels[k]`'s view:
  ## what a tile holds has changed.
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.pending = ReadRequest()
  if not keepTiles:
    state.tiles[k].setLen 0
    p.level = Level()
    p.viewLevel = Level()
    (p.relevel, p.levelSince, p.levelAsked) = (true, p.requestGen, false)
  inc p.revision
  state.requestView(k)


proc resample*(state: var AppState; k: int; relevel = false; readAhead = true) =
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.samplesGen = p.requestGen
  if relevel: (p.relevel, p.levelSince, p.levelAsked) = (true, p.requestGen, false)
  p.pending = ReadRequest()
  inc p.revision
  state.requestView(k, readAhead)


proc followGeophone*(state: var AppState) =
  ## Asks again for the view of each panel whose low-end restoration is no longer the one its
  ## reader was asked for: the constants, the reference or the project's choice changed.
  for k in 0 ..< state.panels.len:
    let now = state.geophoneShown(state.panels[k])
    if now != state.panels[k].geophone:
      state.panels[k].geophone = now # (also when there is nothing to ask)
      state.resample(k, relevel = true)


proc reorder*(state: var AppState; k: int) =
  ## Tells `panels[k]`'s reader its layer 0's new order and asks again for
  ## the view, which stays as it is. The tiles in the old order are drawn
  ## until the first one in the new order comes (`drainInbox`), so the plot
  ## never goes blank; each tile names its own traces, so what the pick and
  ## the display header say always matches what is drawn.
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.orderGen = p.requestGen
  p.setShown(@[])
  p.pending = ReadRequest()
  inc p.revision
  if not state.readers[k].isNil:
    state.readers[k].sortBy(p.orderGen, p.layers[0].order)
  state.requestView(k)

proc takeOrder*(state: var AppState; k: int; m: sink Msg) =
  ## Takes the positions for panel `k` and restores the applied keys if the sort failed.
  state.panels[k].setShown(move m.positions)
  if m.sortFailure.text.len > 0:
    state.panels[k].layers[0].order = move m.appliedOrder
    state.log.add(move m.sortFailure)

proc refreshAround*(state: var AppState; k: int): bool =
  template p: untyped = state.panels[k]
  var at = -1
  for j, c in state.arounds:
    if c.panel == p.id: at = j
  let wanted = p.layers.len > 0 and
    p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0]))
  if not wanted:
    if at >= 0: state.arounds.delete at
    p.around = AroundInfo()
    return false
  if p.shown.len == 0 or p.layout.traces == 0:
    return false # the reader has not said what is shown (a sort in flight): what was kept stays
  let d = p.layers[0].display
  let (bi, v) = state.viewOfPanel(k)
  var sig = hash(int(p.sourceGen)) !& hash(int(p.orderGen)) !& hash(int(p.samplesGen)) !&
    hash(p.shown.len) !& hash(bi) !& hash(v.revision) !& hash(d.normBeforeMs) !&
    hash(d.normAfterMs) !& hash(p.layout.samples) !& hash(p.layout.dtMs) !& hash(p.layout.t0Ms)
  let stride = max(1, p.shown.len div 64) # (the order shown, sampled: a sort changes it)
  for i in countup(0, p.shown.high, stride): sig = sig !& hash(p.shown[i])
  if bi >= 0:
    sig = sig !& hash(int(state.breaks[bi].state)) !& hash(int(v.guided)) !&
      hash(int(v.model.source)) !& hash(v.model.v1) !& hash(v.model.interceptMs) !&
      hash(v.model.v2) !& hash(v.model.crossover)
  sig = !$sig
  if at >= 0 and state.arounds[at].sig == sig: return false
  var cache = AroundCache(panel: p.id, sig: sig, built: if at >= 0: state.arounds[at].built + 1
                          else: 1)
  var own = newSeq[float64](p.shown.len)
  var modelled = 0
  var breaks = FirstBreaks()
  if bi >= 0: breaks = state.shownBreaks(k)
  for i, t in p.shown:
    let m = breaks.modelOf(t)
    own[i] = if m.isNaN or m.classify == fcInf or m.classify == fcNegInf: NaN
             else: m + breaks.plotShift(t, p.layout.t0Ms)
    if not own[i].isNaN: inc modelled
  let centres = fillGaps(own, MaxNeighbourGap).times
  cache.entries = entriesAround(p.shown, centres)
  # a window the reader would not make (fewer than 8 samples on the record: the model past its
  # end, a window of a sample or two) is a whole-trace trace here, so the count is true
  let layout = p.layout
  func usable(e: WindowEntry): bool =
    let w = windowSpan(e.centreMs, d.normBeforeMs, d.normAfterMs, layout.t0Ms, layout.dtMs, 0,
      layout.samples)
    w.a <= w.b
  cache.entries.keepItIf(it.usable)
  var interpolated = 0
  for i, t in p.shown:
    if own[i].isNaN and not cache.entries.centreOf(t).isNaN: inc interpolated
  let i = state.shownFile(k)
  let waiting = modelled == 0 and ((bi >= 0 and breaks.state == bkComputing) or
    (bi < 0 and i >= 0 and not state.sessions[i].derived and
    p.layers[0].source.kind == lsRecord))
  cache.info = AroundInfo(traces: p.shown.len, interpolated: interpolated,
    mode: if modelled > 0: amOn elif waiting: amWaiting else: amNoModel)
  cache.info.whole = if cache.info.mode == amOn: p.shown.len - cache.entries.len
                     else: p.shown.len
  p.around = cache.info
  if at >= 0: state.arounds[at] = cache else: state.arounds.add cache
  true


const
  FloatValues* = 32_768 ## values in view the Float gain takes its level from, at most

# ------------------------------------------------- panels and the FFT cursor --


proc followHidden*(state: var AppState) =
  ## After every change: a panel whose gather's killed traces, hidden (a
  ## setting), are not those its reader leaves out (a kill, a restore, an
  ## undo, the setting turned on or off) shows its gather again without
  ## them (or with them), at the same scales and place.
  for k in 0 ..< state.panels.len:
    if state.panels[k].templateWait:
      if not state.templatePending(k): state.newSource(k) # the check answered: read it now
      continue
    let (i, traces) = state.shownTraces(k)
    if i >= 0:
      if state.templatePending(k): continue # the check is made again: the plot stays as it is
      let want = state.hiddenOf(k, state.sessions[i].path, traces)
      if want != state.panels[k].hidden: state.newSource(k)

proc timeRead*(state: var AppState; t: Tile) =
  ## Takes in how long tile `t`'s read waited for the drive.
  if t.cached or t.chunks == 0 or t.request.count == 0: return
  let ms = t.readTime.inMicroseconds.float64 / 1000 * 64 / float64(t.request.count)
  for s in state.speeds.mitems:
    if s.panel == t.panel:
      s.ms = (s.ms + ms) / 2
      return
  state.speeds.add (t.panel, ms)


proc settleGain*(state: var AppState; k: int; by: CommandOrigin) =
  ## After a change of display, view or tiles of `panels[k]` (`by` whom: a
  ## tile is the data's own): Fixed takes its amplitude from the data shown
  ## when it has none yet (and the settings keep it, for new plots and the
  ## next run, when they wait for one too), and Float takes its level from
  ## the data now in view (keeping the one before when no tile holds any of
  ## it yet).
  template p: untyped = state.panels[k]
  if p.layers.len == 0: return
  template d: untyped = state.panels[k].layers[0].display
  case d.effectiveGain(p.kind)
  of dgFixed:
    # (the record's: not one that stands in for it while it is worked out)
    if not usable(d.fixedClip) and usable(p.level.clip) and not p.relevel:
      d.fixedClip = p.level.clip
      inc p.revision
      # kept for the next run too, as a typed amplitude is
      let clip = d.fixedClip
      if p.role == prAux:
        state.change(by, s):
          if s.aux.display.gain == dgFixed and not usable(s.aux.display.fixedClip):
            s.aux.display.fixedClip = clip
      else:
        state.change(by, s):
          if s.plot.display.gain == dgFixed and not usable(s.plot.display.fixedClip):
            s.plot.display.fixedClip = clip
  of dgFloat:
    var values: seq[float32]
    for i in countdown(state.tiles[k].high, 0): # the newest tile that meets the view
      if values.len == 0:
        state.tiles[k][i].valuesInView(p.view, FloatValues, values)
    if values.len > 0:
      let level = levelOf(values, d.clipPercentile, state.scratch)
      if usable(level.clip):
        p.viewLevel = level
        inc p.revision
  else: discard

proc noteScales*(state: var AppState) =
  ## While the amplitude is read in physical units: one Messages line for the shown record,
  ## when a file is shown, or the sensors change, or the choice is made: how many of its
  ## traces convert, how many lack a descale in the file, how many lack a sensor. Looks at
  ## the main panel's newest tile that carries the file's scales; reads no file.
  if state.settings.amplitudeIn != aiPhysical:
    state.scalesNoted = ""
    return
  let k = state.findPanel(MainPanel)
  if k < 0 or state.tiles[k].len == 0: return
  let shown = state.shownFile(k)
  if shown < 0: return
  let stamp = (state.sessions[shown].path, state.panels[k].revision, state.project.revision)
  if stamp == state.scalesStamp: return
  state.scalesStamp = stamp
  var at = -1
  for i in countdown(state.tiles[k].high, 0):
    if state.tiles[k][i].scales.len > 0 and
        state.tiles[k][i].scales.len == state.tiles[k][i].keys.len:
      at = i
      break
  if at < 0: return
  var key = state.sessions[shown].path & "|"
  for r in state.sensors: key.add $r.component & ":" & $r.value & $r.unit & ";"
  if key == state.scalesNoted: return
  state.scalesNoted = key
  let plan = initCalibrationPlan(state.sensors.calibrationOf)
  var typed, fromFile, volts, noVolts, noSensor, other, conflicts = 0
  for i, keys in state.tiles[k][at].keys:
    let r = scaleSample(plan, keys, state.tiles[k][at].scales[i], 1.0, aiPhysical)
    case r.kind
    of skValue:
      if r.unit == auVolt: inc volts
      elif r.source == ssFile: inc fromFile
      else: inc typed
      if r.conflict: inc conflicts
    of skNoVolts: inc noVolts
    of skNoSensor: inc noSensor
    of skCounts, skNotFitting, skKept: inc other
  state.log.add(sevInfo, "project", "Physical units, " & state.sessions[shown].name & ": " &
    $(typed + fromFile + volts) & " of " & $state.tiles[k][at].keys.len &
    " traces shown convert, " & $typed & " with the typed sensor, " & $fromFile &
    " with the file's own sensitivity, " &
    (if volts > 0: $volts & " in volts only (auxiliary), " else: "") &
    $noVolts & " lack a descale in the file, " & $noSensor & " lack a sensor for their " &
    "component" & (if other > 0: ", " & $other & " are left as recorded" else: "") &
    (if conflicts > 0: "; " & $conflicts & " differ from the file's headers" else: "") & ".")

proc holdCursor*(state: var AppState; cmd: Command) =
  ## `ckSpectrumCursor`: a spectrum window's cursor held at a bin's
  ## frequency and on a curve (within those its plot shows), or let go.
  let w = state.findSpectrum(cmd.spectrum)
  if w < 0:
    state.ignore(cmd, "there is no spectrum window " & $cmd.spectrum)
    return
  template sw: untyped = state.spectra[w]
  if cmd.cursor.held and sw.spectrum.raw.len == 0:
    state.ignore(cmd, sw.title & " has no spectrum to put its cursor on")
    return
  let was = (sw.cursor, sw.cursorHz, sw.cursorCurve)
  let moved = sw.holdAt(cmd.cursor) # a frequency and a curve, kept so by `followSpectrum`
  if cmd.origin == coAgent: # the keys never ask past the plot
    for words in moved: state.log.add(sevInfo, "spectrum", sw.title & "'s cursor: " & words)
  if (sw.cursor, sw.cursorHz, sw.cursorCurve) != was: inc sw.revision

proc stepTrace*(state: var AppState; cmd: Command) =
  ## `ckStepTrace`: the next (or previous) trace of the record, in the
  ## order shown, selected alone, and the plot scrolled to keep it in view.
  ## Nothing while the plot's sort is on its way (`sorting`).
  ## From an FFT window of one trace: from its trace; else from the
  ## selection (the trace clicked last; else its last, or its first going
  ## back: `stepStart`), else the trace under the pointer, else the first in
  ## view. A frozen FFT window keeps its trace and steps the plot's
  ## selection (from its own trace while nothing is selected or under the
  ## pointer). One not frozen follows that selection, as every other change
  ## of the plot (`followSpectra`).
  if cmd.stepBy == 0:
    state.ignore(cmd, "a step of 0 traces")
    return
  let w = if cmd.spectrum != LiveSpectrum: state.findSpectrum(cmd.spectrum) else: 0
  if w < 0:
    state.ignore(cmd, "there is no FFT window " & $cmd.spectrum)
    return
  let panel = if w > 0: state.spectra[w].panel
              elif cmd.spectrumOf == NoPanel: MainPanel
              else: cmd.spectrumOf
  let k = state.findPanel(panel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if i < 0 or not state.panels[k].laidOut or state.panels[k].shown.len == 0 or state.sorting(k):
    state.ignore(cmd, if i >= 0 and state.sorting(k): "the plot's sort is on its way"
                      else: "the plot shows no trace to step through")
    return
  template p: untyped = state.panels[k]
  let s = state.sessions[i]
  # A frozen FFT window keeps its trace: it steps the plot's selection (from
  # its own trace while nothing is selected or under the pointer).
  let frozen = w > 0 and state.spectra[w].frozen
  let own = if w > 0 and state.spectra[w].traces.len == 1 and state.spectra[w].traces[0] in s:
              p.shown.find(state.spectra[w].traces[0] - s.base)
            else: -1
  var start = if frozen: -1 else: own
  if start < 0: start = state.selection.stepStart(p.shown, s.base, cmd.stepBy)
  if start < 0: start = own
  let to = if start >= 0: start + cmd.stepBy
           else: visiblePositions(p.layout, p.view).a
  if to notin 0 ..< p.shown.len:
    state.ignore(cmd, "the record " & (if to < 0: "starts" else: "ends") & " there")
    return
  let trace = s.base + p.shown[to]
  state.selection.select([trace], smReplace)
  state.keepSelected()
  # The plot keeps it in view: scrolled by as little as it takes.
  var v = p.view
  let width = v.traces.hi - v.traces.lo
  if float64(to) - 0.5 < v.traces.lo: v.traces = Span(lo: float64(to) - 0.5,
    hi: float64(to) - 0.5 + width)
  elif float64(to) + 0.5 > v.traces.hi: v.traces = Span(lo: float64(to) + 0.5 - width,
    hi: float64(to) + 0.5)
  v = kept(v, p.viewLimits(v.columns))
  if v != p.view:
    p.view = v
    inc p.jumps # set by `core`: the frontend follows
    state.requestView(k)
    state.settleGain(k, cmd.origin)
  # A frozen FFT window keeps its trace; one not frozen follows the selection
  # `followSpectra` picks from this step.
  if frozen and cmd.origin == coAgent:
    state.log.add(sevInfo, "spectrum", state.spectra[w].title & " is frozen: it keeps its " &
      "trace (the plot's selection stepped to trace " & $(p.shown[to] + 1) & ")")
