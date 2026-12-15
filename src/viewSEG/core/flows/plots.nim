## The FFT windows and a panel's view asked again, above `base`, which it imports. A panel's
## tiles are asked of its reader when its view, its samples or its order change
## (`requestView`, `refetch`, `resample`, `reorder`), with the effective edits it was drawn
## with kept (`keepEffectiveOf`), and the pages around its record when what they show
## changed (`refreshAround`). The FFT windows are asked of the spectrum reader, a thread
## started when first needed (`askSpectrum`, `askAgain`), opened, shown, followed and closed
## (`openSpectrum`, `showSpectrum`, `followSpectrum`, `closeSpectrum`), their answers taken
## (`takeSpectrum`); the live one follows the main panel (`followLive`). A panel and an open
## file are found by id (`panel`, `session`), which raise `KeyError` when there is none.
## And the analysis windows (New plot) as the windows read them: the list and a window by id
## (`plots`, `findPlot`), what waits for an answer (`analysisQueued`, `plotsWaiting`), a
## window's traces named (`traceNames`); the file reference of a record and the words said of
## it (`hasFileReference`, `fileReferenceName`, `vibReferencePlace`, `vibRefWords`), and a
## vibrator's identity, profile and converter (`vibTopKey`, `vibratorOf`, `vibProfileOf`,
## `vibConverter`). Those read the trace identification codes and sample intervals of a few
## traces from the file's map on this thread (`traceKeys`, listed in tests/tfilesystem.nim);
## nothing else here reads a file: the spectrum reader and the panels' readers do, on their
## threads.

import std/[algorithm, hashes, importutils, math, os, sequtils, sets, strutils, tables, times]
import parseSEG
import ../[analysis, analysisreader, appstate, breaknorm, command, correlateread, edits,
  firstbreaks, inbox, jobs, log, mapstate, panels, pathlist, project, reader, references, selection,
  session, settings, signatures, spectra, spectrumreader, stationmoves, tiles, traceids, tracerules,
  vibjudge, vibprofile, zoom]
import ../app/messagefile
from ../reads/files import chosenReference, editsAt, effectiveKey, gatherOf, keyOf, pilotOfRecord,
  recordText, reversedOwnOrRule, shownTraces, traceKilled, traceRules
from ../reads/panels import findSpectrum, gatherKind, shownBreaks, slowDrive, viewOfPanel
from ../reads/settings import hasVibProfileInEffect, vibProfileInEffect
from ../reads/spectra import axisT0Of, editsStamp, filtersText, liveTraces, ownKeyOf, pilotKeyOf,
  sameFollow, shiftsOfTraces, spanOf, spectrumFilters, spread
import base

privateAccess(AppState)
privateAccess(LiveKey)
privateAccess(BreakView)
privateAccess(AroundCache)

proc resample*(state: var AppState; k: int; relevel = false; readAhead = true)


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
  # zoom does not change it: whole traces here too.
  let wholeTraces = filters.len > 0 or ownHz or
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
    filters: filters, filterAux: p.layers[0].processing.aux,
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
  ## Asks again for `panels[k]`'s view: what its samples hold has changed
  ## (the polarity, an edit, the filters). The tiles from before are drawn
  ## until the first one after the change comes (`drainInbox`), so the plot
  ## never goes blank; with `relevel`, that tile sets the panel's level
  ## again; without `readAhead`, the view alone is asked for.
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.samplesGen = p.requestGen
  if relevel: (p.relevel, p.levelSince, p.levelAsked) = (true, p.requestGen, false)
  p.pending = ReadRequest()
  inc p.revision
  state.requestView(k, readAhead)


proc reorder*(state: var AppState; k: int) =
  ## Tells `panels[k]`'s reader its layer 0's new order and asks again for
  ## the view, which stays as it is. The tiles in the old order are drawn
  ## until the first one in the new order comes (`drainInbox`), so the plot
  ## never goes blank; each tile names its own traces, so what the pick and
  ## the display header say always matches what is drawn.
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.orderGen = p.requestGen
  p.shown.setLen 0
  p.pending = ReadRequest()
  inc p.revision
  if not state.readers[k].isNil:
    state.readers[k].sortBy(p.orderGen, p.layers[0].order)
  state.requestView(k)

# ------------------------------------------------------------- spectra --

proc spectrumReaderFor(state: var AppState; path: string): lent SpectrumReader =
  ## The spectrum reader, started when first needed; one stuck in a drive
  ## that does not answer is left to end on its own when `path` is another
  ## file (a request of that file waits for it).
  if not state.spectrumReader.isNil and state.spectrumReader.silentFor >= StallAfter and
      state.spectrumReader.readingPath != path:
    state.spectrumReader.leave()
    state.leftSpectrumReaders.add move state.spectrumReader
  if state.spectrumReader.isNil:
    state.spectrumReader = newSpectrumReader(state.inbox.poster, state.jobs.holdRelease)
  state.spectrumReader



proc effectiveOfTraces(state: AppState; i: int; traces: openArray[int]): EffectiveEdits =
  ## The effective edits (the file's own with the project's rules) of the range that holds
  ## `traces`, file indices of `sessions[i]`: what every graph of them is made from.
  let s = state.sessions[i]
  let span = spanOf(traces)
  if s.filePtr == nil:
    return EffectiveEdits(reversed: state.editsAt(s.path).listIn(teReversed, span),
      own: state.editsAt(s.path).plotFiltersIn(span))
  state.traceRules.effectiveEdits(s.filePtr[], state.editsAt(s.path), span)


proc reversedOf*(state: AppState; i: int; traces: openArray[int]): seq[int] =
  ## Those of `traces` effectively reversed (the file's own reversal or a project rule's,
  ## against reverse-all: not both), ascending. The one list every graph flips.
  let eff = state.effectiveOfTraces(i, traces)
  let all = state.editsAt(state.sessions[i].path).allReversed
  for t in traces:
    if (eff.reversed.binarySearch(t) >= 0) != all: result.add t
  result.sort()



proc ownOfTraces*(state: AppState; i: int; traces: openArray[int]): seq[FilterEntry] =
  ## The own filters of `traces` as the readers of the plot's filters need them,
  ## ascending: the file's, or a rule's on a trace with none, and a trace excluded from the
  ## plot's filters (by the file or a rule) has its own run instead of them.
  if traces.len == 0: return
  for f in state.effectiveOfTraces(i, traces).own:
    if f.trace in traces: result.add f



func killedOf*(state: AppState; i: int; e: FileEdits; traces: openArray[int]): seq[int] =
  ## Those of `traces` (file indices of `sessions[i]`) killed in `e` or by a project rule,
  ## in their order. `e` comes from `editsAt`, which finds a file's edits under any of its
  ## paths.
  for t in traces:
    if e.has(teKilled, t) or state.traceKilled(i, t): result.add t



proc askSpectrum(state: var AppState; w: int; i: int; traces: seq[int];
    window: (float64, float64); processing: Processing): bool =
  ## Asks the spectrum reader for window `spectra[w]`'s spectrum of
  ## `traces` (indices in open file `sessions[i]`, killed ones left out)
  ## over `window` (ms; NaN: the whole trace); false when the file cannot
  ## be held (a job needs it to itself).
  let s = state.sessions[i]
  if not state.jobs.hold(s.path): return false
  let e = state.editsAt(s.path)
  var killed = state.killedOf(i, e, traces) # (under its key: `keyOf`)
  killed.sort()
  let own = state.ownOfTraces(i, traces)
  let reversed = state.reversedOf(i, traces)
  let shifts = shiftsOfTraces(e, traces)
  inc state.spectrumGen
  template sw: untyped = state.spectra[w]
  let axisT0 = sw.axisT0Ms
  sw.asked = state.spectrumGen
  sw.waiting = true
  sw.killed = killed
  sw.editsSeen = state.editsStamp(e)
  sw.ownKey = ownKeyOf(e, traces, state.rulesRevision)
  sw.filters = filtersText(processing)
  inc sw.asks
  inc sw.revision
  state.spectrumReaderFor(s.path).ask SpectrumAsk(id: sw.id, gen: state.spectrumGen,
    session: int(s.id), file: s.filePtr, view: s.correlatedView, path: s.path, size: s.size,
    traces: traces,
    killed: killed, reversed: reversed, allReversed: e.allReversed, own: own,
    shifts: shifts,
    fromMs: window[0], toMs: window[1], axisT0Ms: axisT0, processing: processing)
  true



proc askAgain*(state: var AppState; w: int): bool =
  ## FFT window `spectra[w]` asked again for its traces over its time, with
  ## the filters it has (`processing`); false when its file is not open any
  ## more or cannot be held now.
  template sw: untyped = state.spectra[w]
  let i = state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1)
  if i < 0: return false
  let s = state.sessions[i]
  let window = if sw.display.time == stVisible and sw.visibleMs.hi > sw.visibleMs.lo:
                 (sw.visibleMs.lo, sw.visibleMs.hi)
               else: (NaN, NaN)
  var traces: seq[int]
  for t in sw.traces:
    if t in s: traces.add t - s.base
  state.askSpectrum(w, i, traces, window, sw.processing)



func killedNow*(state: AppState; sw: SpectrumWindow): (bool, seq[int], int) =
  ## Whether the kills among FFT window `sw`'s traces changed since it
  ## asked (its file's edits moved on); the killed ones now, ascending, and
  ## the edits' revision. Its file not open: unchanged.
  result = (false, @[], sw.editsSeen)
  let i = state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1)
  if i >= 0:
    let s = state.sessions[i]
    let e = state.editsAt(s.path)
    if state.editsStamp(e) != sw.editsSeen:
      var traces: seq[int] = @[]
      for t in sw.traces:
        if t in s: traces.add t - s.base
      var killed = state.killedOf(i, e, traces)
      killed.sort()
      result = (killed != sw.killed, killed, state.editsStamp(e))


proc followLive(state: var AppState) =
  ## The live panel, while on screen and not frozen, asked again when what
  ## it is of changed (the traces in view or selected, the record, the
  ## file, the time in view, the filters, a kill, a shown trace's own
  ## filter or reversal, reverse-all). Nothing is asked while it is hidden.
  template live: untyped = state.spectra[0]
  if live.display != state.settings.spectrum.live:
    live.display = state.settings.spectrum.live
    inc live.revision
  if not live.shown or live.frozen: return
  let k = state.findPanel(MainPanel)
  let i = if k >= 0: state.shownFile(k) else: -1
  var key = LiveKey(session: NoSession)
  var chosen = soNothing
  var count = 0
  if i >= 0 and state.panels[k].layers.len > 0:
    template p: untyped = state.panels[k]
    (key.traces, chosen, count) = state.liveTraces(k, i)
    key.session = state.sessions[i].id
    key.window = if live.display.time == stVisible and p.view.timeMs.hi > p.view.timeMs.lo:
                   (p.view.timeMs.lo, p.view.timeMs.hi)
                 else: (NaN, NaN)
    key.processing = spectrumFilters(p)
    let e = state.editsAt(state.sessions[i].path)
    key.killed = state.killedOf(i, e, key.traces)
    key.own = ownKeyOf(e, key.traces, state.rulesRevision)
  if sameFollow(key, state.liveKey): return
  state.liveKey = key
  if key.traces.len == 0:
    # Nothing to show: what is shown goes, and an answer on its way is dropped.
    if not state.spectrumReader.isNil: state.spectrumReader.cancel(LiveSpectrum)
    live.traces.setLen 0
    live.chosen = soNothing
    live.file = ""
    live.record = ""
    live.spectrum = Spectrum()
    live.waiting = false
    live.since = state.spectrumGen + 1 # nothing asked before is taken
    inc live.revision
    return
  let s = state.sessions[i]
  if state.askSpectrum(0, i, key.traces, key.window, key.processing):
    live.chosen = chosen
    live.file = s.name
    live.record = s.recordText(key.traces[0])
    live.traces = key.traces.mapIt(it + s.base)
    live.first = key.traces[0]
    live.chosenCount = count
    live.processing = key.processing
    live.visibleMs = state.panels[k].view.timeMs
    live.axisT0Ms = state.axisT0Of(k)
  else:
    state.liveKey = LiveKey(session: NoSession) # asked again once it can be held


proc stampSpectrum*(state: var AppState; w, k, i: int)


proc openSpectrum*(state: var AppState; cmd: Command) =
  ## `ckSpectrum`: a new FFT window of `cmd.spectrumTraces` (else the
  ## selected traces) of the panel's file, a snapshot asked for at once.
  let k = state.findPanel(if cmd.spectrumOf == NoPanel: MainPanel else: cmd.spectrumOf)
  let i = if k >= 0: state.shownFile(k) else: -1
  if k < 0:
    state.ignore(cmd, $cmd.spectrumOf & " does not exist")
    return
  if i < 0:
    state.ignore(cmd, "the panel shows no file")
    return
  if state.spectra.len > MaxSpectrumWindows:
    state.ignore(cmd, $MaxSpectrumWindows & " FFT windows are open; close one first")
    return
  let s = state.sessions[i]
  var ids = cmd.spectrumTraces
  var chosen = soTrace
  if ids.len == 0:
    for t in state.selection.selected:
      if t in s: ids.add t
    chosen = soSelection
  var traces: seq[int]
  var outside = 0
  for t in ids:
    if t in s: traces.add t - s.base
    else: inc outside
  traces.sort()
  traces = deduplicate(traces, isSorted = true)
  let count = traces.len
  traces.spread(state.panels[k].layout.samples)
  if traces.len == 0 and ids.len == 0:
    # nothing selected: the window opens saying what to click, and the selection fills it
    template p: untyped = state.panels[k]
    state.spectra.add SpectrumWindow(id: freeSpectrumId(state.spectra),
      display: cmd.spectrumShow, chosen: soNothing, heldOpen: true, file: s.name, panel: p.id,
      visibleMs: p.view.timeMs, axisT0Ms: state.axisT0Of(k), processing: spectrumFilters(p),
      since: state.spectrumGen + 1)
    state.spectra[^1].filters = filtersText(state.spectra[^1].processing)
    state.stampSpectrum(state.spectra.high, k, i)
    state.change(cmd.origin, x):
      x.spectrum.window = cmd.spectrumShow
    return
  if traces.len == 0:
    state.ignore(cmd, "none of the traces is in " & s.name)
    return
  if traces.len > 1 and chosen == soTrace: chosen = soSelection
  template p: untyped = state.panels[k]
  var w = SpectrumWindow(id: freeSpectrumId(state.spectra), display: cmd.spectrumShow,
    chosen: chosen, heldOpen: true, file: s.name, record: s.recordText(traces[0]),
    traces: traces.mapIt(it + s.base), first: traces[0], chosenCount: count,
    visibleMs: p.view.timeMs, axisT0Ms: state.axisT0Of(k), panel: p.id,
    processing: spectrumFilters(p))
  w.filters = filtersText(w.processing)
  state.spectra.add w
  let window = if w.display.time == stVisible and p.view.timeMs.hi > p.view.timeMs.lo:
                 (p.view.timeMs.lo, p.view.timeMs.hi)
               else: (NaN, NaN)
  state.spectra[^1].since = state.spectrumGen + 1 # a closed window's answers are not its
  if not state.askSpectrum(state.spectra.high, i, traces, window, w.processing):
    state.spectra.delete state.spectra.high
    state.ignore(cmd, s.name & " is busy (a job needs it to itself)")
    return
  state.stampSpectrum(state.spectra.high, k, i)
  state.change(cmd.origin, x):
    x.spectrum.window = cmd.spectrumShow
  if outside > 0:
    state.log.add(sevWarning, s.name, $outside & " of the traces given are not in " & s.name &
      ": left out of the spectrum.")


proc followSpectrum*(state: var AppState) =
  ## After every change: the live panel follows what it is of
  ## (`followLive`). FFT windows follow with the New plot windows
  ## (`followSpectra`, the same pick). Each window's held cursor stays at
  ## its frequency and on its curve when the spectrum changes or the curves
  ## drawn do (`followCursor`).
  state.followLive()
  for sw in state.spectra.mitems:
    if sw.followCursor(): inc sw.revision


proc showSpectrum*(state: var AppState; cmd: Command) =
  ## `ckSpectrumDisplay`: how a window shows its spectrum, and whether it is
  ## frozen. A new time window asks again (an FFT window over the time it
  ## shows); the live panel keeps it for the next run, a new FFT window
  ## starts as the last one changed. Frozen, a window keeps the traces and
  ## the file it shows; unfrozen, it follows the plot at once.
  let w = state.findSpectrum(cmd.spectrum)
  if w < 0:
    state.ignore(cmd, "there is no spectrum window " & $cmd.spectrum)
    return
  template sw: untyped = state.spectra[w]
  let was = sw.display
  if cmd.spectrum == LiveSpectrum:
    if cmd.frozen != sw.frozen:
      sw.frozen = cmd.frozen
      inc sw.freezeApplies
      inc sw.revision
    state.change(cmd.origin, x):
      x.spectrum.live = cmd.spectrumShow
    return # `followSpectrum` asks again
  sw.display = cmd.spectrumShow
  let wasFrozen = sw.frozen
  sw.frozen = cmd.frozen # unfrozen, `followSpectra` follows the plot at once
  if sw.frozen != wasFrozen: inc sw.freezeApplies
  if wasFrozen and not sw.frozen: sw.heldOpen = false
  inc sw.revision
  state.change(cmd.origin, x):
    x.spectrum.window = cmd.spectrumShow
  if was.time != sw.display.time:
    if state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1) < 0:
      state.log.add(sevWarning, "spectrum", "The file of " & sw.title & " is not " &
        "open any more: its spectrum stays over the time it had.")
      return
    discard state.askAgain(w) # the filters it has (frozen or not)


proc closeSpectrum*(state: var AppState; cmd: Command) =
  ## `ckCloseSpectrum`: the FFT window goes, its work with it.
  let w = state.findSpectrum(cmd.spectrum)
  if cmd.spectrum == LiveSpectrum:
    state.ignore(cmd, "the live spectrum panel is hidden from the Window menu")
    return
  if w < 0:
    state.ignore(cmd, "there is no FFT window " & $cmd.spectrum)
    return
  if not state.spectrumReader.isNil: state.spectrumReader.cancel(cmd.spectrum)
  state.spectra.delete w
  if state.spectra.len == 1 and not state.spectra[0].shown:
    state.spectrumReader.forget() # no window needs the traces at hand


proc takeSpectrum*(state: var AppState; m: sink Msg) =
  ## A spectrum for a window still open, newer than the one it shows (an
  ## older one is stale: dropped); while the live panel follows a pan, each
  ## answer is a request behind, and showing it beats waiting.
  let w = state.findSpectrum(m.spectrum.id)
  if w >= 0 and m.spectrum.gen > state.spectra[w].spectrum.gen and
      m.spectrum.gen >= state.spectra[w].since and m.spectrum.gen <= state.spectra[w].asked:
    template sw: untyped = state.spectra[w]
    sw.waiting = m.spectrum.gen < sw.asked
    let words = m.spectrum.filters
    sw.spectrum = move m.spectrum
    if words.len > 0: sw.filters = words
    inc sw.revision


proc refreshAround*(state: var AppState; k: int): bool =
  ## Keeps the windows of record panel `panels[k]` for the scope "each trace, around the first
  ## break" (`core/breaknorm`) up to date with the model its overlay would show
  ## (`shownBreaks`): the centre of each trace is the model's time where the overlay draws
  ## its bar (header alignment added), else interpolated from near neighbours in the order
  ## shown. Made again only when the result, the model, the record or the order changed;
  ## true then, so the caller asks the reader again. `Panel.around` says what it found.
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
             else: m + breaks.shiftOf(t)
    if not own[i].isNaN: inc modelled
  let centres = centresAround(own).centres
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


proc stampSpectrum*(state: var AppState; w, k, i: int) =
  ## Remembers what chose FFT window `spectra[w]`'s traces, so a later
  ## change of the selection, the record, the file or the sort asks again.
  template sw: untyped = state.spectra[w]
  template p: untyped = state.panels[k]
  sw.pickSession = int(state.sessions[i].id)
  sw.pickGather = if p.layers.len > 0: p.layers[0].source.gather else: -1
  sw.pickSelected = state.selection.selectedRevision
  sw.pickOrder = p.orderGen
  sw.pickSource = p.sourceGen
  sw.pickShown = p.shown.len


func plotsUse*(state: AppState; file: SessionId): bool

const MaxVibratorTraces* = 16
  ## traces a vibrator signature is opened on at most: those its roles
  ## choose from

const MaxPlotTraces* = 256
  ## traces a spectrogram averages at most (more chosen are taken evenly);
  ## a curve view draws the first `MaxAnalysisCurves`

func plots*(state: AppState): lent seq[AnalysisWindow] {.inline.} =
  ## The analysis windows, in the order opened.
  state.plots

func findPlot*(state: AppState; id: int): int =
  ## The index in `plots` of window `id`; -1 when there is none.
  for i, w in state.plots:
    if w.id == id: return i
  -1

func selectedIn*(state: AppState; i: int): int =
  ## How many of the selected traces are of open file `sessions[i]`; 0 for
  ## none, or no such file.
  result = 0
  if i in 0 ..< state.sessions.len:
    let s = state.sessions[i]
    for t in state.selection.selected:
      if t in s: inc result

proc traceNames*(state: AppState; w: AnalysisWindow): seq[string] =
  ## Window `w`'s traces as the curves call them ("trace 12": its place in
  ## its file), in its order; "trace ?" for one whose file is not open.
  for t in w.traces:
    let i = state.findTrace(t)
    result.add(if i >= 0: "trace " & $(t - state.sessions[i].base + 1) else: "trace ?")

func analysisQueued*(state: AppState): int =
  ## Analysis requests waiting to be served (not the one under way). Quick
  ## selection changes must not leave a pile: the latest of a window wins.
  if state.analysisReader.isNil: 0 else: state.analysisReader.queued

func plotsWaiting*(state: AppState): seq[string] =
  ## The windows whose numbers are on their way, by title.
  for w in state.plots:
    if w.waiting: result.add w.title

func plotsUse*(state: AppState; file: SessionId): bool =
  ## Whether an analysis window is of traces of open file `file`: then
  ## showing another file in the plot keeps it open.
  let i = state.findSession(file)
  if i < 0: return false
  let s = state.sessions[i]
  for w in state.plots:
    if w.traces.len > 0 and w.traces[0] in s: return true
  false

proc analysisReaderFor*(state: var AppState; path: string): lent AnalysisReader =
  ## The analysis reader, started when first needed; one stuck in a drive
  ## that does not answer is left to end on its own when `path` is another
  ## file.
  if not state.analysisReader.isNil and state.analysisReader.silentFor >= StallAfter and
      state.analysisReader.readingPath != path:
    state.analysisReader.leave()
    state.leftAnalysisReaders.add move state.analysisReader
  if state.analysisReader.isNil:
    state.analysisReader = newAnalysisReader(state.inbox.poster, state.jobs.holdRelease)
  state.analysisReader

const SweepTraceCode* = 6'i16 ## SEG-Y's trace identification code of a sweep: a pilot

proc traceDtMs(s: Session; index: int): float64 =
  ## The sample interval of trace `index`, in ms; 0 when it has none.
  if s.filePtr == nil or index notin 0 ..< s.filePtr[].len: return 0
  let k = s.filePtr[].traceKeys(index)
  let us = if k.intervalUs > 0 and k.intervalUs < Inf: k.intervalUs
           else: s.filePtr[].sampleIntervalUs(index)
  if us > 0 and us < Inf: us / 1000 else: 0

proc keptIntervalMs*(s: Session; traces, killed: openArray[int]): float64 =
  ## The sample interval, in ms, of the first trace the analysis reader
  ## would keep: not killed, not dead, with an interval. 0 when it would
  ## keep none. The interval gate uses this, not `traces[0]`.
  if s.filePtr == nil: return 0
  let f = s.filePtr
  for t in traces:
    if t in 0 ..< f[].len and t notin killed and f[].traceKeys(t).status != tsDead:
      let dt = traceDtMs(s, t)
      if dt > 0: return dt
  0.0

const
  MaxCodeScan* = 64 ## traces of a record whose identification codes are read on the UI thread
  NoFileReference* = "This record has no trace with trace identification code 21 " &
    "(the vibrator reference)."

proc vibRefWords*(state: AppState; w: AnalysisWindow): string

func fileReferenceName*(words: string): string =
  ## What a window calls the record's own reference when it is drawn: "This record's recorded
  ## reference" or "This record's aux reference", from `words` (`vibRefWords`).
  "This record's " & words[4 .. ^1]

proc fileReferencePlace*(s: Session; g: int): int =
  ## The place, among the auxiliary traces of gather `g`, of its trace with the
  ## vibrator reference code (counted from 1); 0 when it has none.
  if g notin 0 ..< s.gathers.len or s.filePtr == nil: return 0
  var aux = 0
  let span = s.gathers[g].traces
  for t in span.a .. min(span.b, span.a + MaxCodeScan - 1): # the first traces only
    if t in 0 ..< s.filePtr[].len and not isSeismic(s.filePtr[].index, t):
      inc aux
      if s.filePtr[].traceKeys(t).traceCode == VibReferenceCode: return aux

proc fileReferenceRule(s: Session; g: int; name: string): PilotRule =
  ## The rule that takes the record's vibrator reference trace whole; `trace` 0 when
  ## the record has none.
  PilotRule(name: name, aux: true, trace: fileReferencePlace(s, g),
    startMs: 0, spanMs: 1e9)

proc hasFileReference*(state: AppState; w: int): bool =
  ## Whether window `plots[w]`'s record has a trace with the vibrator reference code (found
  ## when the window last asked, not at every frame).
  state.plots[w].fileRef

proc vibReferencePlace*(state: AppState; w: int): int =
  ## The place, among window `plots[w]`'s traces, of the one with the vibrator
  ## reference code; -1 when none has it.
  template pw: untyped = state.plots[w]
  result = -1
  if pw.traces.len == 0: return
  let i = state.findTrace(pw.traces[0])
  if i < 0 or state.sessions[i].filePtr == nil: return
  let s = state.sessions[i]
  for n, t in pw.traces:
    let local = t - s.base
    if result < 0 and local in 0 ..< s.filePtr[].len and
        s.filePtr[].traceKeys(local).traceCode == VibReferenceCode: result = n

proc pilotFollowKey*(state: AppState; w: int): string =
  ## "" unless window `plots[w]` is a correlation (or an envelope) against the chosen
  ## pilot of the record; else its trace and what changes it: a reversal, a kill, its
  ## own filter.
  template pw: untyped = state.plots[w]
  if pw.view notin {avCorrelation, avEnvelope} or pw.traces.len == 0: return ""
  var rule = PilotRule()
  if pw.params.fileReference: rule.trace = -1 # the record's own
  else:
    if state.chosenRef.len == 0 or not state.refsLoaded: return ""
    let at = state.refs.findId(state.chosenRef)
    if at < 0 or not state.refs.entries[at].isPilot: return ""
    rule = pilotRuleOf(state.refs.entries[at])
  let i = state.findTrace(pw.traces[0])
  if i < 0: return ""
  let s = state.sessions[i]
  let e = state.editsAt(s.path)
  let g = s.gatherOf(pw.traces[0] - s.base)
  if pw.params.fileReference: rule = fileReferenceRule(s, g, "")
  if rule.trace < 1: return "none|" & NoFileReference
  let (rt, _, problem) = s.pilotOfRecord(g, rule, e, state.traceRules)
  if rt < 0: return "none|" & problem
  $rt & "|" & pilotKeyOf(e, rt)

proc showCorrelationProblem*(state: var AppState; w: int; problem, name: string) =
  ## The correlation window says `problem` and draws nothing. A later answer
  ## cannot put the old curves back.
  template pw: untyped = state.plots[w]
  if not state.analysisReader.isNil: state.analysisReader.cancel(pw.id)
  inc state.plotGen
  pw.asked = state.plotGen
  pw.waiting = false
  pw.result = AnalysisResult(view: avCorrelation, gen: state.plotGen, id: pw.id,
    problem: problem)
  pw.reference = name
  pw.archiveSeen = state.chosenRef
  pw.archiveRev = state.refsRev
  pw.pilotKey = state.pilotFollowKey(w)
  pw.since = state.plotGen
  if "no longer in the archive" in problem: pw.goneNote = problem
  else: pw.goneNote = ""
  inc pw.revision

proc correlationBlock*(state: AppState; dtMs: float64): tuple[problem, name: string] =
  ## Why a correlation cannot use the chosen reference, and that reference's
  ## name when it has one. `problem` "" : it can, and `name` is it.
  if state.chosenRef.len == 0:
    return (NoReferenceChosen, "")
  if not state.refsLoaded:
    return ("the reference archive is still being read", state.chosenRef)
  let at = state.refs.findId(state.chosenRef)
  if at < 0:
    return (referenceGone(state.chosenRef), state.chosenRef)
  let e = state.refs.entries[at]
  if e.missing or e.blocked:
    return (referenceGone(e.name), e.name)
  if dtMs > 0 and e.intervalUs > 0:
    let rdt = e.intervalUs / 1000
    if abs(rdt - dtMs) > 1e-9 * max(rdt, dtMs):
      return (intervalRefusal(rdt, dtMs), e.name)
  ("", e.name)

proc chosenReferenceFor*(state: var AppState; w: int; s: Session; dtMs: float64;
    edits: FileEdits; a: var AnalysisAsk): tuple[problem, name: string] =
  ## Window `plots[w]`'s chosen reference, for a correlation and an envelope
  ## alike: `a` is told which (a trace of the record by the rule, or an archive
  ## file) and the window's `reference` is its name; else the `problem` that
  ## it cannot be used (none chosen, gone, another interval, a record with no
  ## such trace) and the name it has.
  template pw: untyped = state.plots[w]
  if pw.params.fileReference:
    # the record's own reference trace, by the rule: no archive involved
    let local = pw.traces[0] - s.base
    let g = s.gatherOf(local)
    let fileName = fileReferenceName(state.vibRefWords(pw))
    let rule = fileReferenceRule(s, g, fileName)
    if rule.trace < 1: return (NoFileReference, fileName)
    var records: seq[int] = @[]
    for t in pw.traces:
      if t in s:
        let gt = s.gatherOf(t - s.base)
        if gt notin records: records.add gt
    if records.len > 1:
      return ("These traces come from " & $records.len &
        " records; a trace of each record needs traces of one record.", fileName)
    let (rt, record, problem) = s.pilotOfRecord(g, rule, edits, state.traceRules)
    if problem.len > 0: return (problem, fileName)
    a.pilotTrace = rt
    a.pilotRule = rule
    a.pilotRecord = record
    a.pilotReversed = state.reversedOwnOrRule(s, rt)
    a.pilotShiftMs = edits.shiftOf(rt)
    a.archiveName = fileName
    pw.reference = fileName
    return ("", fileName)
  let blocked = state.correlationBlock(dtMs)
  if blocked.problem.len > 0: return blocked
  let e = state.refs.entries[state.refs.findId(state.chosenRef)]
  if e.isPilot:
    # a trace of the record this window is of, by the rule: each record has
    # its own pilot, found from the keys already held
    let rule = pilotRuleOf(e)
    let local = pw.traces[0] - s.base
    var records: seq[int] = @[]
    for t in pw.traces:
      if t in s:
        let g = s.gatherOf(t - s.base)
        if g notin records: records.add g
    if records.len > 1:
      return ("These traces come from " & $records.len &
        " records; a trace of each record needs traces of one record.", e.name)
    let (rt, record, problem) = s.pilotOfRecord(s.gatherOf(local), rule, edits,
      state.traceRules)
    if problem.len > 0: return (problem, e.name)
    a.pilotTrace = rt
    a.pilotRule = rule
    a.pilotRecord = record
    a.pilotReversed = state.reversedOwnOrRule(s, rt)
    a.pilotShiftMs = edits.shiftOf(rt)
    a.archiveName = e.name
  else:
    a.archivePath = state.refsHome / e.file
    a.archiveName = e.name
    a.archiveIntervalUs = e.intervalUs
  pw.reference = e.name
  ("", e.name)

proc recordCodes*(s: Session; g: int): seq[int16] =
  ## The identification codes of the traces of gather `g`, in order.
  if g notin 0 ..< s.gathers.len or s.filePtr == nil: return
  let span = s.gathers[g].traces
  for t in span.a .. min(span.b, span.a + MaxCodeScan - 1):
    result.add(if t in 0 ..< s.filePtr[].len: s.filePtr[].traceKeys(t).traceCode else: 0'i16)


func vibTopKey*(state: AppState; pw: AnalysisWindow): string =
  ## What the top frequency typed in vibrator window `pw` is kept under: the project
  ## reference's id when the window is measured against a stored one (a trace of each
  ## record, a pilot, is the recorded trace), else `RecordedKey` and the file layout (the
  ## key the roles use: the record's trace count and codes), so a file of another kind
  ## never takes a top typed for this one.
  result = RecordedKey
  if pw.traces.len > 0:
    let i = state.findTrace(pw.traces[0])
    if i >= 0:
      let s = state.sessions[i]
      let g = s.gatherOf(pw.traces[0] - s.base)
      if g in 0 ..< s.gathers.len:
        result = recordedTopKey(s.recordCodes(g), s.gathers[g].traces.len)
  if pw.params.projectReference and state.chosenRef.len > 0 and
      state.refsLoaded:
    let at = state.refs.findId(state.chosenRef)
    if at >= 0 and not state.refs.entries[at].isPilot: result = state.chosenRef

func vibTyped*(state: AppState; pw: AnalysisWindow): float64 =
  ## The top frequency typed for window `pw`'s reference: the window's own, else the one
  ## kept in the open project; NaN when none is.
  let key = state.vibTopKey(pw)
  result = pw.params.tops.topOf(key)
  if result.isNaN and state.inProject:
    result = topsOf(state.project.doc.vibTops).topOf(key)

func sigVibrator(s: Session): int =
  ## The vibrator a signature file's sweep was made by (the QC record's ID); 0 when it is not
  ## known or the file is no signature file.
  if s.isSignature and s.signature.info.vibrator > 0: s.signature.info.vibrator else: 0

proc vibratorOf*(state: AppState; w: AnalysisWindow): int =
  ## The vibrator of the sweep window `w` shows; 0 when it is not known.
  let i = if w.traces.len > 0: state.findTrace(w.traces[0]) else: -1
  if i >= 0: sigVibrator(state.sessions[i]) else: 0

func seedHundred*(params: var AnalysisParams; p: VibQcProfile; fromProject = true) =
  ## The project's one 100 % force (`fromProject`, else the run's own), in the unit and set it
  ## was given in, as a window opens with it, whatever vibrator's sweep it shows (NaN when
  ## there is none: not judged on force).
  let h = p.hundredOf
  params.forceHundredPct = h.pct
  params.forceHundredUnit = if h.pct.isNaN: "" else: h.unit
  (params.forceHundredSet, params.forceHundredSetKnown) = if h.pct.isNaN: (params.accelSet, true)
    else: (h.accelSet, h.setKnown)
  params.forceHundredHow = h.how
  params.forceHundredFile = h.file
  params.forceHundredAtPct = h.atPct
  params.forceHundredVibrator = h.vibrator
  params.forceHundredFromProfile = fromProject and not h.pct.isNaN

func hundredConflictNote*(state: AppState; w: AnalysisWindow): string =
  ## What a signature window says when its project kept different 100 % forces for vibrators
  ## (an older version did): there is none until one is set from a sweep, and the force is not
  ## judged. "" otherwise, or when the file gives its own.
  if state.hasVibProfileInEffect and
      w.params.forceHundredPct.isNaN and w.result.hundredWords.len == 0:
    result = state.vibProfileInEffect.hundredConflict

proc vibProfileOf*(state: AppState; w: AnalysisWindow): VibQcProfile =
  ## Vibrator window `w`'s settings as a profile: the limits, window, harmonics, set, the
  ## force scale in force, a typed 100 % force and drive level, the chosen reference's
  ## archive id and the top typed for it. Nothing read from the file but its name.
  let p = w.params
  let refId = if p.projectReference and state.chosenReference.len > 0:
      state.chosenReference
    else: ""
  let key = state.vibTopKey(w)
  var top = p.tops.topOf(key)
  if top.isNaN and state.inProject: top = topsOf(state.project.doc.vibTops).topOf(key)
  profileOf(p.qc, p.qcWindowMs, p.harmonics, p.accelSet, state.settings.forceScale,
    p.forceHundredPct, p.targetPct, refId, top, p.forceHundredUnit, p.forceHundredSet,
    w.file, p.roles.judge, p.reactionMassKg, p.baseplateMassKg, p.forceHundredWeighted,
    p.forceHundredHow, p.forceHundredAtPct, p.forceHundredVibrator, p.forceHundredSetKnown,
    p.forceHundredFile)

proc signatureAsk*(state: AppState; s: Session; p: AnalysisParams): SignatureAsk =
  ## What a signature file adds to the Vibrator window's ask: the user's force scale (the
  ## ground force in newtons, display and verdict only), the 100 % force the file itself
  ## gives, and the controller's QC record (a `.vib`'s through its pair).
  let f = s.signature
  result = SignatureAsk(given: true, isDat: f.kind == sgDat,
    setA: f.kind == sgVib and p.accelSet == asA)
  let scale = state.settings.forceScale
  # (a drive level nobody typed is NaN: the default 100 gives no 100 % force)
  result.applyFileScale(f.kind, scale.datCountsPerLbf, scale.vibAccMvPerCount,
    f.info.weights, p.accelSet == asA, f.qc.valid, f.qc.targetForceLbf, p.targetPct)
  case f.kind
  of sgDat:
    if f.qc.valid:
      result.ctlFrom = "this file"
      result.ctl = f.qc.brief
      result.ctl.valid = true
      result.correlationStored = f.qc.correlationStored
      result.correlationLagZero = f.qc.correlationLagZero
  of sgVib:
    if f.pair.len > 0 and f.pairQc.valid:
      result.ctlFrom = "the .dat of this sweep"
      result.ctl = f.pairQc
  of sgNone: discard

proc vibConverter*(state: AppState; w: AnalysisWindow): bool =
  ## Whether window `w`'s traces are laid out as the external converter's SEG-Y from a
  ## signature file lays them out (`isConverterLayout`).
  var codes: seq[int16] = @[]
  for n in 0 ..< min(w.traces.len, 5):
    let i = state.findTrace(w.traces[n])
    let local = if i >= 0: w.traces[n] - state.sessions[i].base else: -1
    if i >= 0 and state.sessions[i].filePtr != nil and
        local in 0 ..< state.sessions[i].filePtr[].len:
      codes.add state.sessions[i].filePtr[].traceKeys(local).traceCode
  isConverterLayout(codes)

proc holdsRecordedReference*(s: Session): bool =
  ## Whether the reference `s` holds is a recorded reference (a signature file, or a
  ## converter's SEG-Y by the codes of its first traces) and not an aux reference (a seismic
  ## record's auxiliary trace). Decided by the file, the same for every window of it.
  var codes: seq[int16] = @[]
  if not s.isSignature and s.filePtr != nil:
    for t in 0 ..< min(5, s.filePtr[].len): codes.add s.filePtr[].traceKeys(t).traceCode
  s.isSignature or isConverterLayout(codes)

proc vibRefWords*(state: AppState; w: AnalysisWindow): string =
  ## What the reference the window's record holds is called: "the recorded reference" on a
  ## signature file or a converter's SEG-Y, else (a seismic record's auxiliary trace) "the
  ## aux reference". The file decides, not the window's traces.
  let at = if w.traces.len > 0: state.findTrace(w.traces[0]) else: -1
  refWords(not (at >= 0 and state.sessions[at].holdsRecordedReference))
