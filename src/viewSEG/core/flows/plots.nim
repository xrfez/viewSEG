## The FFT windows, the analysis windows (New plot) and a panel's view asked again, above
## `base`, which it imports, and `survey`, whose `projectChanged` it calls.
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
##
## The FFT windows are asked of the spectrum reader, a thread started when first needed
## (`askSpectrum`, `askAgain`), opened, shown, followed and closed (`openSpectrum`,
## `showSpectrum`, `followSpectrum`, `closeSpectrum`), and their answers taken
## (`takeSpectrum`); the live one follows the main panel (`followLive`).
##
## The analysis windows are read by the windows: the list and a window by id (`plots`,
## `findPlot`), what waits for an answer (`analysisQueued`, `plotsWaiting`), a window's traces
## named (`traceNames`); the file reference of a record and the words said of it
## (`hasFileReference`, `fileReferenceName`, `vibReferencePlace`, `vibRefWords`,
## `vibRefNoun`), and a
## vibrator's identity, profile and converter (`vibTopKey`, `vibratorOf`, `vibProfileOf`,
## `vibConverter`). A window is opened on a panel's traces (`plotsCanOpen`, `openPlot`), its
## numbers asked of the analysis reader, a thread started when first needed (`askPlot`),
## shown again as its view or parameters change (`showPlot`), its cursor held
## (`holdPlotCursor`), its answer taken (`takeAnalysis`), and closed (`closePlot`). A vibrator
## plot's roles and weights are chosen, kept and said (`codeRoles`, `vibRoleChoices`,
## `vibTraceNames`, `vibWeights`, `vibWeightFindings`, `vibChoiceNotes`, `vibRolesLine`);
## those kept in the project's document are written later (`projectChanged`). Each window,
## like an FFT window, follows the plot it came from: its traces, record and filters
## (`followPlots`, `followSpectra`); the files a following window keeps open are said and let
## go (`filesHeldByFollow`, `releaseFollowed`).
##
## Trace identification codes and sample intervals come from the index's cached
## keys. Only the spectrum, analysis and panel readers read the file, on their threads.

import std/[algorithm, hashes, importutils, math, monotimes, options, os, sequtils, sets, strutils,
  tables, times]
import parseSEG
from processSEG/qc/breakline import fillGaps
import ../[agentlevels, analysis, analysisreader, appstate, breaknorm, command, coordreport,
  correlateread, edits, filelist, filesystem, firstbreaks, geophonefix, inbox, jobs, join, log,
  mapstate, panels,
  pathlist, project, reader, references, selection, session, settings, signatures, spectra,
  spectrumreader, stationmoves, tiles, traceids, tracerules, vibjudge, vibprofile, watch, zoom]
import ../app/[messagefile, plotbook, surveystate, vibchoices]
from ../analysis/plotnames import MaxPlotTraces
from ../plotoptions import applied
from ../reads/files import checkingWords, chosenReference, editsAt, editsChecking, effectiveKey,
  gatherOf, hiddenOf, keyOf,
  pilotOfRecord, recordText, reversedOwnOrRule, samePath, shownTraces, traceKilled, traceRules
from ../reads/helpers import usable
from ../reads/panels import findSpectrum, gatherKind, joinedOf, shownBreaks, slowDrive, viewOfPanel
from ../reads/settings import hasVibProfileInEffect, keeps, sensors, vibProfileInEffect
from ../reads/spectra import axisT0Of, editsStamp, filtersText, liveTraces, ownKeyOf, pilotKeyOf,
  sameFollow, shiftsOfTraces, spanOf, spectraUse, spectrumFilters, spread
import base
from survey as flowSurvey import projectChanged

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(LiveKey)
privateAccess(BreakView)
privateAccess(AroundCache)
privateAccess(Overlay)
privateAccess(KeptStep)

export MaxPlotTraces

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



func killedOf(state: AppState; i: int; e: FileEdits; traces: openArray[int]): seq[int] =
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



type
  KilledNow = object
    ## The kills among an FFT window's traces now, against what it asked.
    changed: bool    ## true when the kill set differs from the one it asked with
    killed: seq[int] ## killed traces now, ascending, if the edits moved; else empty
    revision: int    ## edits' revision if they moved; else the one already seen

func killedNow(state: AppState; sw: SpectrumWindow): KilledNow =
  ## Whether the kills among FFT window `sw`'s traces changed since it
  ## asked (`changed`; its file's edits moved on); the killed ones now,
  ## ascending (`killed`), and the edits' revision (`revision`). Its file
  ## not open: unchanged.
  result = KilledNow(revision: sw.editsSeen)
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
      result = KilledNow(changed: killed != sw.killed, killed: killed,
        revision: state.editsStamp(e))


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


proc stampSpectrum(state: var AppState; w, k, i: int)


proc openSpectrum*(state: var AppState; cmd: Command) =
  ## `ckSpectrum`: a new FFT window of `cmd.spectrumTraces` (else the
  ## selected traces) of the panel's file. With traces to show, a snapshot
  ## is asked for at once. With none named and none selected, the window
  ## opens empty and waits for a selection; nothing is asked.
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


proc clearProjectPlots*(state: var AppState) =
  ## Drops the old project's plot windows and their outstanding requests.
  for i in 1..<state.spectra.len:
    if not state.spectrumReader.isNil: state.spectrumReader.cancel(state.spectra[i].id)
  state.spectra.setLen 1
  if not state.spectra[0].shown: state.spectrumReader.forget()
  if not state.analysisReader.isNil:
    for w in state.plots: state.analysisReader.cancel(w.id)
  state.plots.setLen 0

proc restoreProjectPlots*(state: var AppState; book: sink PlotBook; startup: bool) =
  ## Makes the project's empty plot windows before the frontend applies its arrangement.
  state.clearProjectPlots()
  var restored = state.plotBook.restore(book, startup)
  let dropped = state.plotBook.book.len - restored.spectra.len - restored.plots.len
  if dropped > 0:
    state.log.add(sevInfo, "project", "--reset-windows dropped " & $dropped &
      (if dropped == 1: " saved plot window." else: " saved plot windows."))
  for w in restored.spectra.mitems: w.since = state.spectrumGen + 1
  for w in restored.plots.mitems: w.since = state.plotGen + 1
  state.spectra.add restored.spectra
  state.plotBook.fillForces(restored.plots, state.settings.plotOptions.vibrator)
  state.plots = move restored.plots

proc restoreProblem[W: SpectrumWindow | AnalysisWindow](w: var W;
    status: SpectrumRestore; problem: string) =
  when W is SpectrumWindow:
    template shown: untyped = w.spectrum.problem
  else:
    template shown: untyped = w.result.problem
  if w.restore != status or shown != problem:
    w.restore = status
    shown = problem
    inc w.revision

proc askRestoredPlot(state: var AppState; w, i: int; traces: seq[int]): bool

func waitsForArchive(state: AppState; window: AnalysisWindow): bool =
  not state.refsLoaded and state.chosenReference.len > 0 and
    ((window.view in {avCorrelation, avEnvelope} and not window.params.fileReference) or
     (window.view == avVibrator and window.params.projectReference))

proc attachRestored(state: var AppState; w, i: int; kind: static[KeptPlotKind]) =
  when kind == kpFft:
    template window: untyped = state.spectra[w]
  else:
    template window: untyped = state.plots[w]
  let s = state.sessions[i]
  if state.editsChecking(s.path):
    window.restoreProblem(srBusy, state.checkingWords(s.path))
  else:
    let traces = state.plotBook.book.resolveTraces(kind, window.id, s.len)
    var matches = false
    if traces.len > 0: matches = s.recordText(traces[0]) == window.record
    if matches:
      when kind == kpAnalysis:
        if state.waitsForArchive(window):
          window.restoreProblem(srBusy, "The reference archive is still being read.")
          return
      var asked: bool
      when kind == kpFft:
        let range = window.visibleMs
        let time = if window.display.time == stVisible and range.hi > range.lo:
                     (range.lo, range.hi)
                   else: (NaN, NaN)
        asked = state.askSpectrum(w, i, traces, time, window.processing)
        if asked:
          window.traces = traces.mapIt(it + s.base)
          if window.chosen == soNothing:
            window.chosen = if traces.len == 1: soTrace else: soSelection
      else:
        asked = state.askRestoredPlot(w, i, traces)
      if asked:
        window.restore = srNone
      else:
        window.restoreProblem(srBusy, s.name & " is busy (a job needs it to itself)")
    else:
      let trace = "trace " & $(window.first + 1)
      let what = if window.record.len > 0: window.record & " was at " & trace else: trace
      window.restoreProblem(srChanged, window.file & " has changed (" & what & "): not shown")

template attachWindow(state: var AppState; w, i, window: untyped) =
  when typeof(window) is SpectrumWindow: state.attachRestored(w, i, kpFft)
  else: state.attachRestored(w, i, kpAnalysis)

proc attachRestoredPlots*(state: var AppState; i: int) =
  ## At file registration, attaches frozen FFT and analysis windows waiting for that file.
  forPlotWindows(state.spectra, state.plots, w, window):
    if window.restore in {srWaiting, srBusy} and samePath(window.path, state.sessions[i].path):
      state.attachWindow(w, i, window)

proc retryRestoredPlots*(state: var AppState) =
  ## Tries a restore waiting for edits, the reference archive or an exclusive job.
  forPlotWindows(state.spectra, state.plots, w, window):
    if window.restore == srBusy:
      var session = -1
      for i, s in state.sessions:
        if samePath(window.path, s.path):
          session = i
          break
      if session >= 0:
        state.attachWindow(w, session, window)
      else:
        window.restoreProblem(srWaiting, window.file & " is not open.")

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
  if wasFrozen and not sw.frozen:
    sw.heldOpen = false
    if sw.restore != srNone:
      sw.restore = srNone
      sw.file = ""
      sw.path = ""
      sw.record = ""
      sw.spectrum = Spectrum(problem: "the plot shows no file")
  inc sw.revision
  state.change(cmd.origin, x):
    x.spectrum.window = cmd.spectrumShow
  if was.time != sw.display.time and sw.restore == srNone:
    if state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1) < 0:
      state.log.add(sevWarning, "spectrum", "The file of " & sw.title & " is not " &
        "open any more: its spectrum stays over the time it had.")
      return
    discard state.askAgain(w) # the filters it has (frozen or not)


proc closeSpectrum*(state: var AppState; cmd: Command) =
  ## `ckCloseSpectrum`: the FFT window goes, its work with it.
  let w = state.findSpectrum(cmd.spectrum)
  if cmd.spectrum == LiveSpectrum:
    state.ignore(cmd, "hide the live spectrum panel from View > Windows > Spectrum")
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


proc stampSpectrum(state: var AppState; w, k, i: int) =
  ## Remembers what chose FFT window `spectra[w]`'s traces, so a later
  ## change of the selection, the record, the file or the sort asks again.
  template sw: untyped = state.spectra[w]
  template p: untyped = state.panels[k]
  let s = state.sessions[i]
  sw.path = if s.derived or s.gathered: "" else: s.path
  sw.pickSession = int(s.id)
  sw.pickGather = if p.layers.len > 0: p.layers[0].source.gather else: -1
  sw.pickSelected = state.selection.selectedRevision
  sw.pickOrder = p.orderGen
  sw.pickSource = p.sourceGen
  sw.pickShown = p.shown.len


func plotsUse*(state: AppState; file: SessionId): bool
  ## Whether an analysis window is of traces of open file `file`: then
  ## showing another file in the plot keeps it open.

const MaxVibratorTraces* = 16
  ## traces a vibrator signature is opened on at most: those its roles
  ## choose from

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
  let i = state.findSession(file)
  if i < 0: return false
  let s = state.sessions[i]
  for w in state.plots:
    if w.traces.len > 0 and w.traces[0] in s: return true
  false

proc analysisReaderFor(state: var AppState; path: string): lent AnalysisReader =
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

const SweepTraceCode = 6'i16 ## SEG-Y's trace identification code of a sweep: a pilot

func traceDtMs*(s: Session; index: int): float64 =
  ## The cached interval in ms for file-local trace `index`, or zero if unavailable.
  if index notin 0 ..< s.file.index.keys.len: return 0
  let us = s.file.index.keys[index].intervalUs
  result = if us > 0 and us < Inf: us / 1000 else: 0

proc keptIntervalMs(s: Session; traces, killed: openArray[int]): float64 =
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
  MaxCodeScan = 64
    ## Maximum number of traces per record whose codes the UI thread reads.

proc vibRefNoun*(state: AppState; w: AnalysisWindow): string
  ## Names the record's reference for labels. Returns "recorded reference" on a signature
  ## file or converter SEG-Y and "aux reference" on other open files. Returns "reference"
  ## when the window has no trace or its file is closed.

func fileReferenceName*(noun: string): string =
  ## The kind of the record's own reference, from `noun` (`vibRefNoun`): "This record's recorded
  ## reference", "This record's aux reference", or "This record's reference" when its file is
  ## closed. The bar adds the record and the trace once that trace is found.
  "This record's " & noun

func noFileReference*(traces: int): string =
  ## Said when the bounded scan finds no vibrator reference in a record of `traces` traces: it
  ## names the first `MaxCodeScan` traces only for a record longer than that.
  let which = if traces > MaxCodeScan: "first " & $MaxCodeScan & " traces" else: "traces"
  result = "None of this record's " & which &
    " has trace identification code 21 (the vibrator reference)."

proc noFileReference(s: Session; g: int): string =
  ## `noFileReference` for gather `g` of `s`.
  let span = if g in 0 ..< s.gathers.len: s.gathers[g].traces else: 0 .. -1
  result = noFileReference(span.b - span.a + 1)

proc fileReferencePlace(s: Session; g: int): int =
  ## The place, among the auxiliary traces of gather `g`, of its trace with the
  ## vibrator reference code (counted from 1). Returns 0 if the first `MaxCodeScan`
  ## traces contain no match.
  if g notin 0 ..< s.gathers.len or s.filePtr == nil: return 0
  var aux = 0
  let span = s.gathers[g].traces
  for t in span.a .. min(span.b, span.a + MaxCodeScan - 1): # the first traces only
    if t in 0 ..< s.filePtr[].len and not isSeismic(s.filePtr[].index, t):
      inc aux
      if s.filePtr[].traceKeys(t).traceCode == VibReferenceCode: return aux

proc fileReferenceRule(s: Session; g: int; name: string): PilotRule =
  ## The rule that takes the record's vibrator reference trace whole; `trace` 0 when
  ## the scan finds none.
  PilotRule(name: name, aux: true, trace: fileReferencePlace(s, g),
    startMs: 0, spanMs: 1e9)

proc hasFileReference*(state: AppState; w: int): bool =
  ## Whether the last scan of up to `MaxCodeScan` traces in the record for window
  ## `plots[w]` found the vibrator reference code.
  state.plots[w].fileRef

proc noFileReference*(state: AppState; w: int): string =
  ## What window `plots[w]` says when its record has no vibrator reference among the traces
  ## the scan reads. Returns "" when there is no record to search.
  template pw: untyped = state.plots[w]
  let i = if w in 0 ..< state.plots.len and pw.traces.len > 0: state.findTrace(pw.traces[0])
    else: -1
  result = ""
  if i >= 0:
    let s = state.sessions[i]
    result = noFileReference(s, s.gatherOf(pw.traces[0] - s.base))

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

proc pilotFollowKey(state: AppState; w: int): string =
  ## "" unless window `plots[w]` is a correlation (or an envelope) against the chosen
  ## pilot of the record; else its trace and what changes it: a reversal, a kill, its
  ## own filter.
  template pw: untyped = state.plots[w]
  if pw.view notin {avCorrelation, avEnvelope} or pw.traces.len == 0: return ""
  var rule = PilotRule()
  if pw.params.fileReference: rule.trace = -1 # the record's own
  else:
    if state.chosenReference.len == 0 or not state.refsLoaded: return ""
    let at = state.refs.findId(state.chosenReference)
    if at < 0 or not state.refs.entries[at].isPilot: return ""
    rule = pilotRuleOf(state.refs.entries[at])
  let i = state.findTrace(pw.traces[0])
  if i < 0: return ""
  let s = state.sessions[i]
  let e = state.editsAt(s.path)
  let g = s.gatherOf(pw.traces[0] - s.base)
  if pw.params.fileReference: rule = fileReferenceRule(s, g, "")
  if rule.trace < 1: return "none|" & noFileReference(s, g)
  let (rt, _, problem) = s.pilotOfRecord(g, rule, e, state.traceRules)
  if rt < 0: return "none|" & problem
  $rt & "|" & pilotKeyOf(e, rt)

proc showReferenceProblem(state: var AppState; w: int; problem, name: string) =
  template pw: untyped = state.plots[w]
  if not state.analysisReader.isNil: state.analysisReader.cancel(pw.id)
  inc state.plotGen
  pw.asked = state.plotGen
  pw.waiting = false
  pw.result = AnalysisResult(view: pw.view, gen: state.plotGen, id: pw.id,
    problem: problem, reference: name, fileReference: pw.params.fileReference)
  pw.archiveSeen = state.chosenReference
  pw.archiveRev = state.refsRev
  pw.pilotKey = state.pilotFollowKey(w)
  pw.since = state.plotGen
  if "no longer in the archive" in problem: pw.goneNote = problem
  else: pw.goneNote = ""
  inc pw.revision

proc showCorrelationProblem*(state: var AppState; w: int; problem, name: string) {.inline.} =
  ## The correlation window names `name`, says `problem` and draws nothing. A later answer
  ## cannot put the old curves back.
  state.showReferenceProblem(w, problem, name)

func fileClosed*(state: AppState; w: AnalysisWindow): bool =
  ## Whether the file of the traces `w` shows is no longer open. False for a window that has
  ## no trace.
  w.traces.len > 0 and state.findTrace(w.traces[0]) < 0

proc correlationBlock(state: AppState; dtMs: float64): tuple[problem, name: string] =
  ## Why a correlation cannot use the chosen reference, and that reference's
  ## name when it has one. `problem` "" : it can, and `name` is it.
  if state.chosenReference.len == 0:
    return (NoReferenceChosen, "")
  if not state.refsLoaded:
    return ("the reference archive is still being read", state.chosenReference)
  let at = state.refs.findId(state.chosenReference)
  if at < 0:
    return (referenceGone(state.chosenReference), state.chosenReference)
  let e = state.refs.entries[at]
  if e.missing or e.blocked:
    return (referenceGone(e.name), e.name)
  if dtMs > 0 and e.intervalUs > 0:
    let rdt = e.intervalUs / 1000
    if abs(rdt - dtMs) > 1e-9 * max(rdt, dtMs):
      return (intervalRefusal(rdt, dtMs), e.name)
  ("", e.name)

proc chosenReferenceFor(state: AppState; w: int; s: Session; dtMs: float64;
    edits: FileEdits; a: var AnalysisAsk): tuple[problem, name: string] =
  ## Window `plots[w]`'s chosen reference, for a correlation and an envelope
  ## alike: `a` is told which (a trace of the record by the rule, or an archive
  ## file). Once found, the record's own reference and a trace of each record
  ## name the record and trace. If it cannot be used, returns its name and the
  ## `problem` (none chosen, gone, another interval or a record with no such trace).
  template pw: untyped = state.plots[w]
  if pw.params.fileReference:
    # the record's own reference trace, by the rule: no archive involved
    let local = pw.traces[0] - s.base
    let g = s.gatherOf(local)
    let fileName = fileReferenceName(state.vibRefNoun(pw))
    let rule = fileReferenceRule(s, g, fileName)
    if rule.trace < 1: return (noFileReference(s, g), fileName)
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
    a.refName = fileName & " (" & record & ", " & pilotWords(rule.aux, rule.trace) & ")"
    return ("", a.refName)
  let blocked = state.correlationBlock(dtMs)
  if blocked.problem.len > 0: return blocked
  let e = state.refs.entries[state.refs.findId(state.chosenReference)]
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
    a.refName = e.name & " (" & record & ", " & pilotWords(rule.aux, rule.trace) & ")"
  else:
    a.archivePath = state.refsHome / e.file
    a.archiveIntervalUs = e.intervalUs
    a.refName = e.name
  a.archiveName = e.name
  result = ("", a.refName)

proc recordCodes(s: Session; g: int): seq[int16] =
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
  if pw.params.projectReference and state.chosenReference.len > 0 and
      state.refsLoaded:
    let at = state.refs.findId(state.chosenReference)
    if at >= 0 and not state.refs.entries[at].isPilot: result = state.chosenReference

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

func seedHundred(params: var AnalysisParams; p: VibQcProfile; fromProject = true) =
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

proc signatureAsk(state: AppState; s: Session; p: AnalysisParams): SignatureAsk =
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

proc holdsRecordedReference(s: Session): bool =
  ## Whether the reference `s` holds is a recorded reference (a signature file, or a
  ## converter's SEG-Y by the codes of its first traces) and not an aux reference (a seismic
  ## record's auxiliary trace). Decided by the file, the same for every window of it.
  var codes: seq[int16] = @[]
  if not s.isSignature and s.filePtr != nil:
    for t in 0 ..< min(5, s.filePtr[].len): codes.add s.filePtr[].traceKeys(t).traceCode
  s.isSignature or isConverterLayout(codes)

proc vibRefNoun*(state: AppState; w: AnalysisWindow): string =
  let at = if w.traces.len > 0: state.findTrace(w.traces[0]) else: -1
  if at >= 0: result = refNoun(not state.sessions[at].holdsRecordedReference)
  else: result = "reference"

proc vibRefWords*(state: AppState; w: AnalysisWindow): string =
  ## Names the reference in a sentence. Uses "this record's reference" when the window has
  ## no trace or its file is closed.
  let noun = state.vibRefNoun(w)
  if noun == "reference": result = "this record's " & noun
  else: result = "the " & noun

proc askPlot*(state: var AppState; w: int): bool =
  ## Requests the filtered traces for `plots[w]`. The reference check uses the
  ## first usable cached interval among traces the reader would keep. Returns
  ## false when the file is closed or an exclusive job prevents a reader's hold.
  template pw: untyped = state.plots[w]
  let i = state.findTrace(if pw.traces.len > 0: pw.traces[0] else: -1)
  if i < 0: return false
  let s = state.sessions[i]
  var traces: seq[int] = @[]
  var labels: seq[string] = @[]
  for t in pw.traces:
    if t in s:
      traces.add t - s.base
      labels.add(if s.isSignature and t - s.base in 0 ..< s.signature.traces.len:
        s.signature.traces[t - s.base].name else: "trace " & $(t - s.base + 1))
  if pw.view in {avCorrelation, avEnvelope}:
    pw.fileRef = fileReferencePlace(s, s.gatherOf(pw.traces[0] - s.base)) > 0
  var a = AnalysisAsk(id: pw.id, view: pw.view, params: pw.params, file: s.filePtr,
    correlated: s.correlatedView, path: s.path, size: s.size, traces: traces, names: labels,
    processing: pw.processing)
  pw.sweep = identityOf(s.signature)
  a.converterOrder = pw.view == avVibrator and state.vibConverter(pw)
  a.aux = not s.holdsRecordedReference
  if s.isSignature:
    a.forceNote = signatureForceNote(s.signature)
    a.sig = state.signatureAsk(s, pw.params)
  # the unit of the file's distances: as imported, else what its headers say
  let joined = state.joinedOf(s.id)
  let imported = joined >= 0 and state.survey.joins[joined].units.file != suNotGiven
  a.unit = if imported: state.survey.joins[joined].units.file else: headerUnitOf(s.crs)
  # the offsets' unit: the import's when joined, else the header's measurement system
  a.offsetUnit = if imported: state.survey.joins[joined].units.file else: offsetUnitOf(s.crs)
  let edits = state.editsAt(s.path)
  let frozenSnapshot = pw.frozen and pw.restore == srNone
  let killed = if frozenSnapshot: pw.killed else: state.killedOf(i, edits, traces)
  if pw.view in {avCorrelation, avEnvelope}:
    # the chosen reference only: none, gone, or another interval is said (a
    # correlation then draws nothing, no auxiliary trace, no first trace; an
    # envelope draws the trace's own phase). The interval is the first trace
    # the reader would keep, not a killed or dead traces[0].
    let dtMs = keptIntervalMs(s, traces, killed)
    var blocked: tuple[problem, name: string] = ("", "")
    if pw.view == avCorrelation or state.chosenReference.len > 0 or pw.params.fileReference:
      blocked = state.chosenReferenceFor(w, s, dtMs, edits, a)
    if pw.view == avCorrelation and blocked.problem.len > 0:
      state.showCorrelationProblem(w, blocked.problem, blocked.name)
      return true
    if pw.view == avEnvelope:
      a.notUsed = blocked.problem
  elif pw.view == avVibrator and not (pw.params.projectReference and state.chosenReference.len > 0):
    # the Ref role's recorded trace is the reference, and the window says why
    a.vibWhy = if state.chosenReference.len == 0: "no project's reference is chosen"
               else: "the project's reference is not used"
  elif pw.view == avVibrator and state.chosenReference.len > 0 and
      state.refsLoaded and state.refs.findId(state.chosenReference) >= 0 and
      state.refs.entries[state.refs.findId(state.chosenReference)].isPilot:
    a.extraNote = ProjectReferencePrefix &
      state.refs.entries[state.refs.findId(state.chosenReference)].name &
      " is a trace of each record, so " & refWords(a.aux) & " is used."
  elif pw.view == avVibrator and state.chosenReference.len > 0:
    # an archive reference stands in for the reference the record holds
    if not state.refsLoaded:
      a.archiveGone = "the reference archive is still being read"
      a.archiveName = state.chosenReference
    else:
      let at = state.refs.findId(state.chosenReference)
      if at < 0:
        a.archiveGone = "the reference \"" & state.chosenReference &
          "\" is no longer in the archive"
        a.archiveName = state.chosenReference
      elif state.refs.entries[at].missing:
        a.archiveGone = "the reference \"" & state.refs.entries[at].name &
          "\" is no longer in the archive (its file is missing)"
        a.archiveName = state.refs.entries[at].name
      else:
        let e = state.refs.entries[at]
        a.archivePath = state.refsHome / e.file
        a.archiveName = e.name
        let span = storedSpan(e)
        a.archiveIntervalUs = e.intervalUs
        a.archiveStartMs = e.timeStart
        a.archiveFromMs = span.fromMs
        a.archiveToMs = span.toMs
        a.archiveWhere = span.where
        a.exactTopHz = generatedTopHz(e)
    a.refName = a.archiveName & " (archive)"
  if pw.view == avVibrator:
    a.topHz = state.vibTyped(pw)
  if pw.view == avVibrator and pw.params.roles.source == rsCodes:
    a.extraNote = (if a.extraNote.len > 0: a.extraNote & "; " else: "") &
      "roles taken from the trace identification codes"
  if not state.jobs.hold(s.path): return false
  # frozen: the kills it was frozen with; else the plot's now
  a.killed = killed.sorted()
  if not frozenSnapshot:
    pw.own = state.ownOfTraces(i, traces)
    pw.shifts = shiftsOfTraces(edits, traces)
    pw.reversed = state.reversedOf(i, traces)
    pw.allReversed = edits.allReversed
    pw.ownKey = ownKeyOf(edits, traces, state.rulesRevision)
  a.own = pw.own
  a.shifts = pw.shifts
  a.reversed = pw.reversed
  a.allReversed = pw.allReversed
  inc state.plotGen
  a.gen = state.plotGen
  pw.asked = state.plotGen
  pw.waiting = true
  pw.killed = a.killed
  pw.editsSeen = state.editsStamp(edits)
  inc pw.asks
  inc pw.revision
  state.analysisReaderFor(s.path).ask a
  if pw.view in {avCorrelation, avEnvelope, avVibrator}:
    pw.archiveSeen = state.chosenReference
    pw.archiveRev = state.refsRev
  pw.pilotKey = state.pilotFollowKey(w)
  true

func waitsToAsk(w: AnalysisWindow): bool =
  # The next answers belong to the replacement file, and none has been requested yet.
  w.waiting and w.asked < w.since

proc blockPlot(state: var AppState; w, i: int; problem: string; awaiting = false)

proc setFrozen(state: var AppState; w: int; frozen: bool) =
  template pw: untyped = state.plots[w]
  pw.frozen = frozen
  inc pw.optionsRevision
  inc pw.revision
  if not frozen and pw.restore != srNone:
    pw.restore = srNone
    state.blockPlot(w, -1, awaitingWords(pw.view), awaiting = true)
  if pw.asked < pw.since:
    # A deferred ask resumes on unfreeze if the replacement trace is still open.
    let trace = if pw.traces.len > 0: pw.traces[0] else: -1
    pw.waiting = not frozen and state.findTrace(trace) >= 0

proc askReopenedPlot*(state: var AppState; w: int) =
  ## Marks an unfrozen window to be asked in `followPlots`. Its old answer stays
  ## visible while an exclusive close prevents a read of the replacement file.
  state.plots[w].since = state.plotGen + 1
  state.plots[w].waiting = true

proc stampPick(state: var AppState; w, k, i: int) =
  ## Remembers what chose window `plots[w]`'s traces, so a later change of
  ## the selection, the record, the file or the sort asks again.
  template pw: untyped = state.plots[w]
  template p: untyped = state.panels[k]
  let s = state.sessions[i]
  pw.path = if s.derived or s.gathered: "" else: s.path
  pw.pickSession = int(s.id)
  pw.pickGather = if p.layers.len > 0: p.layers[0].source.gather else: -1
  pw.pickSelected = state.selection.selectedRevision
  pw.pickOrder = p.orderGen
  pw.pickSource = p.sourceGen
  pw.pickShown = p.shown.len

func pickChanged(state: AppState; w, k, i: int): bool =
  ## Whether the plot's choice of traces moved on since window `plots[w]`
  ## last followed it.
  template pw: untyped = state.plots[w]
  template p: untyped = state.panels[k]
  let gather = if p.layers.len > 0: p.layers[0].source.gather else: -1
  pw.pickSession != int(state.sessions[i].id) or pw.pickGather != gather or
    pw.pickSelected != state.selection.selectedRevision or pw.pickOrder != p.orderGen or
    pw.pickSource != p.sourceGen or pw.pickShown != p.shown.len

proc gatherOrder(state: AppState; k, i: int): seq[int] =
  ## File indices of the gather `panels[k]` shows, in the order shown once
  ## the reader has said, else the gather's own order.
  result = @[]
  if state.panels[k].layers.len == 0: return
  let s = state.sessions[i]
  let g = state.panels[k].layers[0].source.gather
  if g notin 0 ..< s.gathers.len: return
  if state.panels[k].shown.len > 0: result = state.panels[k].shown
  else:
    for t in s.gathers[g].traces: result.add t

proc codeRolesIn(s: Session; fileTraces: openArray[int]; roles: VibRoles;
    accelSet = asB): (bool, VibRoles) =
  ## `roles` with the places the identification codes of `fileTraces` (indices in `s`'s
  ## file, the window's order) give, and whether they gave any. For a `.vib` judged on set A
  ## its codes (258, 257, 267) stand for the reaction mass, baseplate and ground force, and
  ## set B's own codes are not looked at.
  var codes: seq[int16] = @[]
  for t in fileTraces:
    codes.add(if t in 0 ..< s.filePtr[].len: s.filePtr[].traceKeys(t).traceCode else: 0'i16)
  if accelSet == asA and s.signature.kind == sgVib:
    for c in codes.mitems:
      c = case c
        of VibSetAMassCode: VibReactionMassCode
        of VibSetABaseplateCode: VibBaseplateCode
        of VibSetAGroundForceCode: VibGroundForceCode
        of VibReactionMassCode, VibBaseplateCode, VibGroundForceCode: 0'i16
        else: c
  var plain = roles
  (plain.source, plain.handFile) = (rsPosition, "")
  let r = plain.withCodeRoles(codes, "")
  (r.source == rsCodes, r)

proc shapeOpened(state: AppState; view: AnalysisView; i: int; traces: var seq[int];
    order: openArray[int] = []) =
  # An envelope keeps the first chosen trace. A vibrator signature
  # opened on one trace takes the record's coded traces when its first traces carry
  # the vibrator codes. Outside a signature file, it adds traces after the first coded
  # trace up to `MaxVibratorTraces`. Without codes it takes the chosen trace and the next
  # three. An f-k opened on fewer than `MinFkTraces` takes the record's seismic traces
  # in `order` (`gatherOrder`) when supplied. Above `MaxPlotTraces`, an f-k keeps the
  # first traces side by side and other views keep evenly spaced traces.
  if traces.len == 0 or i < 0: return
  let s = state.sessions[i]
  if view == avEnvelope and traces.len > 1: traces.setLen 1
  if view == avVibrator:
    if traces.len == 1:
      let g = s.gatherOf(traces[0])
      if g in 0 ..< s.gathers.len:
        let record = s.gathers[g].traces
        if traces[0] in record:
          # A record with the vibrator's codes (in its first traces) opens the window on its
          # coded traces, whichever trace was chosen, then the traces after the first of
          # them up to the cap, so any trace of the group can be picked for a role; else the
          # chosen trace and the next three.
          var coded: seq[int] = @[]
          for t in record.a .. min(record.b, record.a + MaxCodeScan - 1):
            let c = s.filePtr[].traceKeys(t).traceCode
            if c in VibReactionMassCode .. VibReferenceCode and coded.len < MaxVibratorTraces:
              coded.add t
          let (isCoded, _) = s.codeRolesIn(coded, VibRoles())
          if isCoded:
            var t = coded[0]
            # (a signature file's window holds its coded traces: the rest are other
            # channels, not candidates for a role)
            while not s.isSignature and coded.len < MaxVibratorTraces and t <= record.b:
              if t notin coded: coded.add t
              inc t
            coded.sort()
            traces = coded
          else:
            for t in traces[0] + 1 .. min(traces[0] + 3, record.b): traces.add t
    if traces.len > MaxVibratorTraces: traces.setLen MaxVibratorTraces
  if view == avFk:
    if traces.len < MinFkTraces:
      let g = s.gatherOf(traces[0])
      if g in 0 ..< s.gathers.len:
        var record: seq[int] = @[]
        var src = @order
        if src.len == 0:
          for t in s.gathers[g].traces: src.add t
        for t in src:
          if isSeismic(s.filePtr[].index, t): record.add t
        if record.len >= MinFkTraces: traces = record
    if traces.len > MaxPlotTraces: traces.setLen MaxPlotTraces
  if traces.len > MaxPlotTraces:
    var kept: seq[int] = @[]
    for j in evenly(traces.len, MaxPlotTraces): kept.add traces[j]
    traces = kept

proc accelSetTraces(s: Session; traces: seq[int]; accelSet: AccelSet): seq[int] =
  ## The traces (indices in `s`'s file) of a `.vib`'s Vibrator window judging `accelSet`: for
  ## set B what it holds already; for set A the reference, both accelerations and the
  ## ground force when computed, in file order. Unchanged if an expected trace is missing.
  result = traces
  if accelSet == asB or s.signature.kind != sgVib or traces.len == 0: return
  let g = s.gatherOf(traces[0])
  if g notin 0 ..< s.gathers.len: return
  let record = s.gathers[g].traces
  var found: seq[int] = @[]
  for t in record.a .. min(record.b, record.a + MaxCodeScan - 1):
    if s.filePtr[].traceKeys(t).traceCode in [VibReferenceCode, VibSetAMassCode,
        VibSetABaseplateCode, VibSetAGroundForceCode]: found.add t
  if found.len == 3 + ord(s.signature.groundForceGiven): result = found

func vibRoleChoices*(state: AppState): lent seq[string] {.inline.} =
  ## Borrows the temporary vibrator roles or the project's choices per file layout.
  if state.project.vib.roleOverride.isSome:
    result = state.project.vib.roleOverride.get
  else:
    result = state.project.doc.vibRoles

proc rolesOf(state: AppState; s: Session; fileTraces: openArray[int]; roles: VibRoles;
    file: string; accelSet = asB): VibRoles =
  ## `roles` of a vibrator signature on `fileTraces` (indices in `s`'s file, the
  ## window's order) of `file`. A choice made by hand on this file stays. Else a choice
  ## remembered for this file layout (the record's trace count and codes) applies; else
  ## the identification codes give them when they are the vibrator's; else the roles are
  ## as they were (the window's order at first).
  result = roles
  if s.isSignature:
    # The channels are named by the file: the codes decide, never a remembered layout or a
    # hand-made choice (the polarity the user chose stays).
    let (found, byCodes) = s.codeRolesIn(fileTraces, roles, accelSet)
    if found: result = byCodes
    # the polarity the user chose for this file layout comes back (the places are the codes');
    # Automatic is never offered here, and M and B have no polarity of their own
    result.massPolarity = poAsRecorded
    result.judge = joRecorded # (what the kind does unless the switch was set for this layout)
    if fileTraces.len > 0:
      let g = s.gatherOf(fileTraces[0])
      var places: array[4, int]
      var polarity = Recorded
      if g in 0 ..< s.gathers.len and state.vibRoleChoices.choiceFor(
          layoutKey(s.recordCodes(g), s.gathers[g].traces.len), places, polarity):
        result.groundForcePolarity = polarity.gf
        result.judge = polarity.judge
    if result.groundForcePolarity == poAutomatic: result.groundForcePolarity = poAsRecorded
    return
  if fileTraces.len == 0 or roles.source == rsHand and roles.handFile == file: return
  let g = s.gatherOf(fileTraces[0])
  if g notin 0 ..< s.gathers.len: return
  let key = layoutKey(s.recordCodes(g), s.gathers[g].traces.len)
  var places: array[4, int]
  var polarity = Recorded
  if state.vibRoleChoices.choiceFor(key, places, polarity):
    let first = s.gathers[g].traces.a
    var mapped: array[4, int]
    var reachable = true
    for i in 0 ..< 4:
      mapped[i] = if places[i] < 0: -1 else: fileTraces.find(first + places[i])
      if places[i] >= 0 and mapped[i] < 0: reachable = false
    if reachable: # a remembered choice is used only when the window holds all its traces
      (result.reference, result.groundForce, result.mass, result.baseplate) =
        (mapped[0], mapped[1], mapped[2], mapped[3])
      (result.source, result.handFile) = (rsRemembered, "")
      # the polarity chosen with them comes back too (a choice kept before polarities
      # were, or left as recorded, is as recorded)
      (result.groundForcePolarity, result.massPolarity, result.judge) = (polarity.gf,
        polarity.mb, polarity.judge)
      return
  let (found, byCodes) = s.codeRolesIn(fileTraces, roles)
  if found: result = byCodes
  elif roles.source in {rsRemembered, rsCodes}:
    # what another file's codes or another layout's choice gave does not carry over
    (result.reference, result.groundForce, result.mass, result.baseplate) = (0, 1, 2, 3)
    result.source = rsPosition

proc askRestoredPlot(state: var AppState; w, i: int; traces: seq[int]): bool =
  template pw: untyped = state.plots[w]
  let s = state.sessions[i]
  let params = pw.params
  pw.traces = traces.mapIt(it + s.base)
  if pw.view == avVibrator:
    pw.params.accelSet = asB
    if s.signature.kind == sgVib:
      let (hasSetA, _) = s.codeRolesIn(traces, VibRoles(), asA)
      let (hasSetB, _) = s.codeRolesIn(traces, VibRoles(), asB)
      pw.params.accelSet = state.plotBook.book.keptSet(pw.id).get(
        if hasSetA and not hasSetB: asA else: asB)
    if s.isSignature:
      let profile = state.vibProfileInEffect
      pw.params.seedHundred(profile)
      pw.params.targetPct = if state.hasVibProfileInEffect: profile.targetPct else: NaN
    pw.params.roles = state.rolesOf(s, traces, pw.params.roles, s.name, pw.params.accelSet)
  result = state.askPlot(w)
  if result:
    pw.filters = filtersText(pw.processing)
  else:
    pw.traces.setLen 0
    pw.params = params

proc vibWindowFile(state: AppState; w: int): int =
  ## The index of the open file window `plots[w]` is of; -1 when none.
  if state.plots[w].traces.len == 0: -1 else: state.findTrace(state.plots[w].traces[0])

proc codeRoles*(state: AppState; w: int): VibRoles =
  ## Window `plots[w]`'s roles as its traces' identification codes give them: with
  ## `source` `rsCodes` when they do, else the window's roles unchanged.
  result = state.plots[w].params.roles
  let i = state.vibWindowFile(w)
  if i < 0: return
  let s = state.sessions[i]
  var local: seq[int] = @[]
  for t in state.plots[w].traces: local.add t - s.base
  let (found, r) = s.codeRolesIn(local, result, state.plots[w].params.accelSet)
  if found: result = r

func holdsChoice(choices: seq[string]; layout: string): bool =
  var places: array[4, int]
  choices.choiceFor(layout, places)

proc editRoleLists(state: var AppState; origin: CommandOrigin;
    edit: proc(value: var seq[string]): KeptFit): EditKept =
  ## Applies `edit` to the roles in effect, and again to what a save writes
  ## when `stores`. The saved list is never a copy of the one in effect.
  let live0 = state.vibRoleChoices
  let kept0 = state.project.doc.vibRoles
  var live = live0
  result = state.applyEdit(origin, knChange, live, state.project.doc.vibRoles, true, edit)
  state.project.vib.setRoles(state.project.doc.vibRoles, live)
  if result.stored: state.projectChanged()
  if result.agentEntry:
    state.log.add(sevInfo, "vibrator signature", AgentEntryWords & ".")
  if origin == coWindow and result.fit != kfSame:
    state.pushKept(KeptStep(kind: kuRoles, agentEntry: result.agentEntry,
      touchedKept: result.stored, roleLive0: live0, roleLive1: live,
      roleKept0: kept0, roleKept1: state.project.doc.vibRoles))

proc chooseLayout(state: var AppState; origin: CommandOrigin; key: string;
    places: array[4, int]; polarity: ChosenPolarity) =
  # A window edit supplies the whole choice for this layout, even when only
  # the temporary list had an entry for it.
  discard state.editRoleLists(origin, proc(value: var seq[string]): KeptFit =
    let next = value.withChoice(key, places, polarity)
    if next == value: return kfSame
    value = next
    kfApplied)

proc rememberRoles(state: var AppState; w: int; roles: VibRoles; origin: CommandOrigin) =
  ## The roles of window `plots[w]`, chosen by hand, are remembered for the layout of its
  ## record in the project, for every later file of that layout.
  let i = state.vibWindowFile(w)
  if i < 0: return
  let s = state.sessions[i]
  let g = s.gatherOf(state.plots[w].traces[0] - s.base)
  if g notin 0 ..< s.gathers.len: return
  let first = s.gathers[g].traces.a
  var places: array[4, int]
  for n, p in [roles.reference, roles.groundForce, roles.mass, roles.baseplate]:
    places[n] = if p in 0 ..< state.plots[w].traces.len:
                  state.plots[w].traces[p] - s.base - first
                else: -1
  state.chooseLayout(origin, layoutKey(s.recordCodes(g), s.gathers[g].traces.len), places,
    ChosenPolarity(gf: roles.groundForcePolarity, mb: roles.massPolarity, judge: roles.judge))

proc rememberSigPolarity(state: var AppState; w: int; polarity: Polarity; judge: JudgeOn;
    origin: CommandOrigin) =
  ## The ground force's polarity and the ground force switch chosen on a signature file's
  ## window are remembered in the project for its layout. The places follow the codes, so the
  ## record's trace of Ref, GF, M and B is the one with code 21, 20, 18 and 19.
  let i = state.vibWindowFile(w)
  if i < 0: return
  let s = state.sessions[i]
  let g = s.gatherOf(state.plots[w].traces[0] - s.base)
  if g notin 0 ..< s.gathers.len: return
  let record = s.gathers[g].traces
  var places = [-1, -1, -1, -1]
  for t in record.a .. min(record.b, record.a + MaxCodeScan - 1):
    case s.filePtr[].traceKeys(t).traceCode
    of VibReferenceCode: (if places[0] < 0: places[0] = t - record.a)
    of VibGroundForceCode: (if places[1] < 0: places[1] = t - record.a)
    of VibReactionMassCode: (if places[2] < 0: places[2] = t - record.a)
    of VibBaseplateCode: (if places[3] < 0: places[3] = t - record.a)
    else: discard
  state.chooseLayout(origin, layoutKey(s.recordCodes(g), record.len), places,
    ChosenPolarity(gf: polarity, judge: judge))

proc forgetRoles(state: var AppState; w: int; origin: CommandOrigin) =
  ## The choice remembered for window `plots[w]`'s layout goes ("Roles from the codes").
  let i = state.vibWindowFile(w)
  if i < 0: return
  let s = state.sessions[i]
  let g = s.gatherOf(state.plots[w].traces[0] - s.base)
  if g notin 0 ..< s.gathers.len: return
  let key = layoutKey(s.recordCodes(g), s.gathers[g].traces.len)
  if not holdsChoice(state.vibRoleChoices, key): return
  discard state.editRoleLists(origin, proc(value: var seq[string]): KeptFit =
    # The document already follows the codes when it has no choice for this layout.
    if not holdsChoice(value, key): return kfSame
    let next = value.withoutChoice(key)
    if next == value: return kfSame
    value = next
    kfApplied)

proc codeWordsOf(state: AppState; w: AnalysisWindow; n: int): string =
  ## The identification code in words of window `w`'s trace number `n` ("vibrator
  ## baseplate (19)"); "" when it has none.
  let i = state.findTrace(w.traces[n])
  if i >= 0 and state.sessions[i].filePtr != nil:
    let local = w.traces[n] - state.sessions[i].base
    if local in 0 ..< state.sessions[i].filePtr[].len:
      let keys = state.sessions[i].filePtr[].traceKeys(local)
      result = traceIdText(int(keys.traceCode), keys.traceCodeRev)

proc vibTraceNames*(state: AppState; w: AnalysisWindow): seq[string] =
  ## The window's traces as the vibrator signature's pickers list them: "trace 7 · code
  ## 30 (optional use)", "trace 1 · vibrator reference (21)"; the number alone
  ## for a trace without a code.
  result = state.traceNames(w)
  for n in 0 ..< w.traces.len:
    let said = state.codeWordsOf(w, n)
    if said.len > 0: result[n] = result[n] & " · " & said

proc rememberedNotUsed(state: AppState; w: AnalysisWindow): bool =
  ## Whether a choice is remembered for the layout of `w`'s record that the window does not
  ## use (it does not hold all the traces the choice names).
  if w.traces.len == 0: return false
  let i = state.findTrace(w.traces[0])
  if i < 0: return false
  let s = state.sessions[i]
  let g = s.gatherOf(w.traces[0] - s.base)
  if g notin 0 ..< s.gathers.len: return false
  var places: array[4, int]
  state.vibRoleChoices.choiceFor(layoutKey(s.recordCodes(g), s.gathers[g].traces.len), places)

proc vibForceNote*(state: AppState; w: int): string =
  ## For a vibrator window of a signature file (plot `w`): what its ground force and masses
  ## are, in words ("M and B are forces already ..."); "" for any other file.
  if w < 0 or w >= state.plots.len: return
  let i = state.vibWindowFile(w)
  if i >= 0 and state.sessions[i].isSignature:
    result = signatureForceNote(state.sessions[i].signature)

proc vibSignature*(state: AppState; w: int): SignatureKind =
  ## Which signature file plot `w` (a Vibrator window) is of; `sgNone` for any other file.
  if w < 0 or w >= state.plots.len: return sgNone
  let i = state.vibWindowFile(w)
  if i >= 0: state.sessions[i].signature.kind else: sgNone

proc vibWeights*(state: AppState; w: int): VibWeights =
  ## The header's weights and sensitivities of the `.vib` plot `w` is of (NaN for any other
  ## file).
  if state.vibSignature(w) == sgVib: state.sessions[state.vibWindowFile(w)].signature.info.weights
  else: VibWeights()

proc vibWeightFindings*(state: AppState): FleetWeights =
  ## The `.vib` header weights of the listed folder, per vibrator (the `.dat` of the sweep tells
  ## which, when it is listed): a vibrator whose sweeps state different weights, or whose weights
  ## differ from those the others state, is flagged (`vibratorWords`). Nothing is corrected.
  var sweeps: seq[tuple[vibrator: int; weights: VibWeights]] = @[]
  for e in state.files.entries:
    if e.kind == fkVib and e.sweep.problem.len == 0:
      var v = 0
      let partner = state.files.pairs.getOrDefault(e.path)
      if partner.len > 0:
        let d = state.files.find(partner)
        if d >= 0 and state.files.entries[d].kind == fkDat:
          v = state.files.entries[d].sweep.vibrator
      sweeps.add (v, e.sweep.weights)
  perVibrator(sweeps)

proc vibChoiceNotes*(state: AppState; w: AnalysisWindow): string =
  ## What the user chose on a signature file's window, in words ("; accelerometer set A, by your
  ## choice; GF reversed for the analysis: your choice"); "" for none, and for any other file.
  let at = if w.traces.len > 0: state.findTrace(w.traces[0]) else: -1
  if at < 0 or not state.sessions[at].isSignature: return
  if state.sessions[at].signature.kind == sgVib and w.params.accelSet == asA:
    result.add "; accelerometer set A, by your choice"
  if w.params.roles.groundForcePolarity == poReversed:
    result.add "; GF reversed for the analysis: your choice"

proc vibRolesLine*(state: AppState; w: AnalysisWindow; long = true): string =
  ## Where each role of a vibrator signature comes from, in one line. `long`: "Ref:
  ## trace 1 (vibrator reference, 21) · Ground force: trace 4 (...) · Mass: ... ·
  ## Baseplate: ... — from the trace identification codes"; else the short form "Ref
  ## trace 1 · GF trace 4 · M trace 3 · B trace 2 — from the trace identification codes".
  let names = state.traceNames(w)
  for (role, short, place) in [("Ref", "Ref", w.params.roles.reference),
      ("Ground force", "GF", w.params.roles.groundForce), ("Mass", "M", w.params.roles.mass),
      ("Baseplate", "B", w.params.roles.baseplate)]:
    if result.len > 0: result.add " · "
    result.add(if long: role & ": " else: short & " ")
    if place in 0 ..< names.len:
      result.add names[place]
      let said = state.codeWordsOf(w, place)
      if long and said.len > 0: result.add " (" & said & ")"
    else: result.add "none"
  result.add " — " & (case w.params.roles.source
    of rsPosition: "in the window's order"
    of rsCodes: "from the trace identification codes"
    of rsHand: "chosen by hand"
    of rsRemembered: "remembered for this file layout")
  let sigAt = if w.traces.len > 0: state.findTrace(w.traces[0]) else: -1
  if w.params.roles.source == rsCodes and state.vibConverter(w):
    result.add "; the baseplate-coded trace is taken as the reaction mass: this layout's two " &
      "force channels are in that order; Swap changes it"
  if long: result.add state.vibChoiceNotes(w)
  if w.params.roles.source in {rsPosition, rsCodes} and state.rememberedNotUsed(w) and
      not (sigAt >= 0 and state.sessions[sigAt].isSignature):
    result.add "; the choice remembered for this file layout is not used: some of its " &
      "traces are not in the window"

func plotsCanOpen*(state: AppState; panel: PanelId): bool =
  ## Whether the analysis windows (FFT, New plot) can be opened on `panel`: it
  ## shows a file. Nothing else is needed: with no trace selected they open
  ## and say what to click.
  let k = state.findPanel(panel)
  k >= 0 and state.shownFile(k) >= 0

proc openEmptyPlot(state: var AppState; cmd: Command; k, i: int) =
  ## A new analysis window with no trace to show (none is selected or under the
  ## pointer): it opens and says what to click, and follows the plot, so a
  ## selection fills it without reopening it.
  template p: untyped = state.panels[k]
  let params = if cmd.plotParams == AnalysisParams():
                 state.settings.plotOptions.applied(cmd.plotView, cmd.plotParams)
               else: cmd.plotParams
  state.plots.add AnalysisWindow(id: freePlotId(state.plots), view: cmd.plotView,
    params: params, panel: p.id, file: state.sessions[i].name, processing: spectrumFilters(p),
    since: state.plotGen + 1)
  state.plots[^1].filters = filtersText(state.plots[^1].processing)
  state.blockPlot(state.plots.high, i, awaitingWords(cmd.plotView), awaiting = true)
  state.stampPick(state.plots.high, k, i)

proc openPlot*(state: var AppState; cmd: Command) =
  ## `ckOpenPlot`: a new analysis window of `cmd.plotTraces` (else the
  ## selected traces of the panel's file, else the trace under the
  ## pointer). A node orientation, when no traces are named, takes the
  ## traces the plot shows, in its order, whatever is selected. With nothing
  ## to show, the window opens empty and says what to click, and a selection
  ## fills it; otherwise the numbers are asked for at once. An envelope is of
  ## the first trace. A vibrator signature opened on one trace takes
  ## the record's coded traces when its first traces carry the vibrator codes. A `.vib`
  ## without ground force keeps the reference and the chosen set's accelerations. Outside a
  ## signature file, it adds traces after the first coded trace up to `MaxVibratorTraces`.
  ## Without codes it takes the chosen trace and the next three. An f-k opened on fewer
  ## than `MinFkTraces` takes the record's seismic traces, up to `MaxPlotTraces` side by side.
  let k = state.findPanel(if cmd.plotOf == NoPanel: MainPanel else: cmd.plotOf)
  let i = if k >= 0: state.shownFile(k) else: -1
  if k < 0:
    state.ignore(cmd, $cmd.plotOf & " does not exist")
    return
  if i < 0:
    state.ignore(cmd, "the panel shows no file")
    return
  if state.plots.len >= MaxAnalysisWindows:
    state.ignore(cmd, $MaxAnalysisWindows & " plot windows are open; close one first")
    return
  let problem = settingProblem(cmd.plotParams, cmd.plotView, state.sessions[i].isSignature)
  if problem.len > 0:
    state.ignore(cmd, problem)
    return
  let s = state.sessions[i]
  var ids = cmd.plotTraces
  if ids.len == 0 and cmd.plotView == avOrientation:
    # the traces the plot shows, in its order, whatever is selected
    for t in state.gatherOrder(k, i): ids.add t + s.base
  if ids.len == 0:
    for t in state.selection.selected:
      if t in s: ids.add t
    ids.sort()
  if ids.len == 0 and state.selection.hover >= 0 and state.selection.hover in s:
    ids.add state.selection.hover
  var traces: seq[int] = @[]
  var outside = 0
  for t in ids:
    if t in s: traces.add t - s.base
    else: inc outside
  traces = deduplicate(traces)
  if traces.len == 0 and ids.len == 0:
    state.openEmptyPlot(cmd, k, i)
    return
  if traces.len == 0:
    state.ignore(cmd, "none of the traces is in " & s.name)
    return
  if cmd.plotView == avFk and traces.len >= MinFkTraces and traces.len > MaxPlotTraces:
    # the first ones, side by side: taken evenly, their spacing would not be
    state.log.add(sevInfo, s.name, "An f-k of the first " & $MaxPlotTraces & " of the " &
      $traces.len & " traces.")
  let order = state.gatherOrder(k, i)
  if cmd.plotView == avFk:
    # the rows go in the order the plot shows, whatever chose them, so the sign
    # of a dip does not depend on how the window was opened
    var rank = initTable[int, int]()
    for j, t in order: rank[t] = j
    traces = traces.sortedByIt(rank.getOrDefault(it, order.len))
  state.shapeOpened(cmd.plotView, i, traces, order)
  let useProfile = cmd.plotView == avVibrator and s.isSignature and
    state.hasVibProfileInEffect and cmd.plotParams == AnalysisParams()
  if cmd.plotView == avVibrator and s.isSignature:
    let accelSet = if useProfile: state.vibProfileInEffect.accelSet
      else: cmd.plotParams.accelSet
    traces = s.accelSetTraces(traces, accelSet)
  template p: untyped = state.panels[k]
  # Settings not given (the built-in ones) open with the options last used for the kind
  let params = if cmd.plotParams == AnalysisParams():
                 state.settings.plotOptions.applied(cmd.plotView, cmd.plotParams)
               else: cmd.plotParams
  var w = AnalysisWindow(id: freePlotId(state.plots), view: cmd.plotView,
    params: params, panel: p.id, file: s.name, record: s.recordText(traces[0]),
    traces: traces.mapIt(it + s.base), first: traces[0], processing: spectrumFilters(p),
    since: state.plotGen + 1)
  w.filters = filtersText(w.processing)
  if w.view == avVibrator:
    if s.signature.kind != sgVib: w.params.accelSet = asB
    if s.isSignature and cmd.plotParams.forceHundredPct.isNaN:
      # a typed 100 % force is its window's: the file's own 100 % is never hidden by a
      # remembered number
      (w.params.forceHundredPct, w.params.forceHundredUnit) = (NaN, "")
    if s.isSignature and cmd.plotParams.targetPct == AnalysisParams().targetPct:
      # so is the drive level: a signature file's window opens with none typed (the box
      # empty), unless the command gives one other than the built-in 100
      w.params.targetPct = NaN
    w.params.forceHundredSet = w.params.accelSet
    if useProfile:
      # a window opened on a file starts from the vibrator QC profile in effect, so two
      # windows agree and one cannot wipe what the other set
      let p = state.vibProfileInEffect
      w.params.qc = p.limits
      (w.params.qcWindowMs, w.params.harmonics) = (p.qcWindowMs, p.harmonics)
      if s.signature.kind == sgVib: w.params.accelSet = p.accelSet
      w.params.seedHundred(p)
      w.params.targetPct = p.targetPct
    if samePlaces(cmd.plotParams.roles, VibRoles()):
      w.params.roles = state.rolesOf(s, traces, w.params.roles, s.name, w.params.accelSet)
    else: # the command names the places: that is a choice made on this file
      w.params.roles.source = rsHand
      w.params.roles.handFile = s.name
    if not s.isSignature and state.hasVibProfileInEffect and
        cmd.plotParams == AnalysisParams() and state.vibConverter(w):
      # a converter's file: the weights of its made ground force and that signal's 100 % force
      # are the profile in effect, so a window opens with them when the profile holds them
      let p = state.vibProfileInEffect
      if not (p.madeReactionKg.isNaN or p.madeBaseplateKg.isNaN):
        (w.params.reactionMassKg, w.params.baseplateMassKg) = (p.madeReactionKg,
          p.madeBaseplateKg)
      if not p.forceHundredWeighted.isNaN:
        w.params.forceHundredWeighted = p.forceHundredWeighted
    if state.inProject:
      # the top frequencies typed in this project come with the window
      for t in topsOf(state.project.doc.vibTops):
        w.params.tops = w.params.tops.withTop(t.reference, t.hz)
  state.plots.add w
  if not state.askPlot(state.plots.high):
    state.plots.delete state.plots.high
    state.ignore(cmd, s.name & " is busy (a job needs it to itself)")
    return
  state.stampPick(state.plots.high, k, i)
  if outside > 0:
    state.log.add(sevWarning, s.name, $outside & " of the traces given are not in " & s.name &
      ": left out of the plot.")

proc keepVibProfile(state: var AppState; had, now: VibQcProfile) =
  ## Writes into the project's vibrator QC profile the settings that differ between
  ## `had` and `now` (one window's before and after a change); with no profile yet,
  ## `now` is the profile. The same difference is applied to a session overlay,
  ## when one is on, and is not copied from it into the document. The change is
  ## said in Messages once it has settled.
  if state.vibProfileOverlay.on:
    let over = state.vibProfileOverlay.value
    var overNext = merged(over, had, now)
    overNext.later = over.later
    state.vibProfileOverlay.value = overNext
  let hasOne = state.project.doc.hasVibProfile
  let stored = state.project.doc.vibProfile
  let next = if hasOne: merged(stored, had, now) else: now
  if state.vibProfileOverlay.on and hasOne and
      state.vibProfileOverlay.value == next:
    state.vibProfileOverlay.on = false
  if hasOne and next == stored: return
  if state.profileNoteAt == MonoTime(): state.profileNoteBase = stored
  state.profileNoteAt = getMonoTime()
  state.profileNoteFile = now.fromFile
  state.project.doc.vibProfile = next
  state.project.doc.vibProfile.later = stored.later
  state.project.doc.hasVibProfile = true
  state.projectChanged()

func oneHundred(state: AppState): VibHundred =
  ## The one 100 % force windows on signature files take: the project's profile's, else (no
  ## project) the run's; none in a project without a profile.
  if state.hasVibProfileInEffect: state.vibProfileInEffect.hundredOf
  elif state.inProject: VibHundred()
  else: state.sessionHundreds.hundredOf

proc reseedHundreds(state: var AppState; but: int) =
  ## Every open Vibrator window on a signature file but `plots[but]` takes the one 100 % force
  ## again, frozen ones too (freezing keeps the sweep shown, not the project's settings), and
  ## the ones it changes are measured again.
  if state.inProject and not state.hasVibProfileInEffect: return
  let fromProject = state.inProject
  let source = if state.hasVibProfileInEffect: state.vibProfileInEffect else: state.sessionHundreds
  for w in 0 ..< state.plots.len:
    if w != but and state.plots[w].view == avVibrator:
      let i = state.vibWindowFile(w)
      if i >= 0 and state.sessions[i].isSignature:
        var params = state.plots[w].params
        params.seedHundred(source, fromProject)
        if params != state.plots[w].params or params.forceHundredFromProfile !=
            state.plots[w].params.forceHundredFromProfile:
          state.plots[w].params = params
          inc state.plots[w].revision
          if not state.askPlot(w):
            state.log.add(sevWarning, "New plot", "The file of " & state.plots[w].title &
              " is not open any more, or busy: it shows what it had.")

proc showPlot*(state: var AppState; cmd: Command) =
  ## `ckPlotDisplay`: sets an analysis window's options and frozen state.
  ## Changed options request new numbers. If a reopened window is waiting to
  ## read the replacement file, its deferred request takes the new options.
  let w = state.findPlot(cmd.plot)
  if w < 0:
    state.ignore(cmd, "there is no plot window " & $cmd.plot)
    return
  template pw: untyped = state.plots[w]
  let sigFile = if pw.view == avVibrator: state.vibWindowFile(w) else: -1
  let signature = sigFile >= 0 and state.sessions[sigFile].isSignature
  let problem = settingProblem(cmd.plotParams, pw.view, signature)
  if problem.len > 0:
    state.ignore(cmd, problem)
    return
  var params = cmd.plotParams
  if signature:
    # a signature file's window: the codes decide the places (the user picks no trace), the
    # accelerometer set is the window's own choice, and the ground force's polarity is as
    # recorded unless the user reverses it, which is remembered for the file layout
    let s = state.sessions[sigFile]
    let had = pw.params.roles
    if s.signature.kind != sgVib: params.accelSet = asB
    if params.accelSet != pw.params.accelSet:
      var local: seq[int] = @[]
      for t in pw.traces: local.add t - s.base
      if params.accelSet == asB:
        # back to set B: the record's coded traces, as a window opens on them
        var seed = @[local[0]]
        state.shapeOpened(avVibrator, sigFile, seed)
        local = seed
      else:
        let before = local
        local = s.accelSetTraces(local, asA)
        if local == before:
          params.accelSet = asB
          state.log.add(sevWarning, s.name, "This record has no accelerometer set A: the " &
            "window keeps set B.")
      if params.accelSet != pw.params.accelSet:
        pw.traces = local.mapIt(it + s.base)
        pw.first = local[0]
        pw.record = s.recordText(local[0])
    var pol = params.roles.groundForcePolarity
    if pol == poAutomatic:
      pol = poAsRecorded
      state.log.add(sevWarning, s.name, "Automatic polarity is not offered for a signature " &
        "file: the ground force stays as recorded unless you reverse it.")
    var local: seq[int] = @[]
    for t in pw.traces: local.add t - s.base
    let (found, byCodes) = s.codeRolesIn(local, had, params.accelSet)
    let judge = params.roles.judge # (the places are the codes'; the switch is the window's)
    params.roles = if found: byCodes else: had
    params.roles.judge = judge
    params.roles.groundForcePolarity = pol
    params.roles.massPolarity = poAsRecorded
    if pol != had.groundForcePolarity or params.roles.judge != had.judge:
      state.rememberSigPolarity(w, pol, params.roles.judge, cmd.origin)
    if not (params.forceHundredPct == pw.params.forceHundredPct or
        (params.forceHundredPct.isNaN and pw.params.forceHundredPct.isNaN)) or
        params.forceHundredUnit != pw.params.forceHundredUnit:
      # a 100 % force typed now: in pound-counts, those of the set judged now (on the other
      # set it is another force, and is not applied)
      (params.forceHundredSet, params.forceHundredSetKnown) = (params.accelSet, true)
    else:
      params.forceHundredSet = pw.params.forceHundredSet
      params.forceHundredSetKnown = pw.params.forceHundredSetKnown
  elif pw.view == avVibrator:
    # where the roles came from is the window's to say: "Roles from the codes" puts the
    # code-given places back (and forgets the layout's remembered choice); a role given
    # another trace is a choice made on this window's file and remembered for its layout;
    # else they stay as they were
    let had = pw.params.roles
    (params.roles.source, params.roles.handFile) = (had.source, had.handFile)
    let byCodes = state.codeRoles(w)
    if cmd.plotParams.roles.source == rsCodes and byCodes.source == rsCodes and
        samePlaces(cmd.plotParams.roles, byCodes) and had.source != rsCodes:
      (params.roles.source, params.roles.handFile) = (rsCodes, "")
      state.forgetRoles(w, cmd.origin)
    elif not samePlaces(params.roles, had):
      (params.roles.source, params.roles.handFile) = (rsHand, pw.file)
      state.rememberRoles(w, params.roles, cmd.origin)
    elif params.roles.groundForcePolarity != had.groundForcePolarity or
        params.roles.massPolarity != had.massPolarity or params.roles.judge != had.judge:
      # a polarity chosen on the window is remembered with the roles, for the layout
      state.rememberRoles(w, params.roles, cmd.origin)
  let profileHad = if signature: state.vibProfileOf(pw) else: VibQcProfile()
  let madeHad = (pw.params.reactionMassKg, pw.params.baseplateMassKg,
    pw.params.forceHundredWeighted, pw.params.roles.judge)
  if pw.view == avVibrator and params.tops != pw.params.tops and state.inProject and
      keeps(cmd.origin):
    # a top frequency typed on the window is kept with its reference in the project
    var kept = topsOf(state.project.doc.vibTops)
    for t in params.tops: kept = kept.withTop(t.reference, t.hz)
    for t in pw.params.tops:
      if params.tops.topOf(t.reference).isNaN: kept = kept.withTop(t.reference, NaN)
    state.project.doc.vibTops = kept.topTexts
    state.projectChanged()
  if pw.view == avVibrator:
    # a 100 % force given now: where, and at which target (the note beside its box), and a word
    # when "Set from this sweep" was pressed on a sweep the controller reports another force for
    func sameValue(x, y: float64): bool = x == y or (x.isNaN and y.isNaN)
    let (a, b) = (params.forceHundredPct, params.forceHundredWeighted)
    if not sameValue(a, pw.params.forceHundredPct) or
        not sameValue(b, pw.params.forceHundredWeighted):
      params.forceHundredFile = if a.isNaN and b.isNaN: "" else: pw.file
      params.forceHundredAtPct = params.targetPct
      params.forceHundredVibrator = if a.isNaN and b.isNaN: 0 else: state.vibratorOf(pw)
      params.forceHundredFromProfile = false
      if params.forceHundredHow == hhSweep and not (a.isNaN and b.isNaN):
        let guard = hundredGuard(pw.result.controllerAvgForcePct, params.targetPct)
        if guard.len > 0: state.log.add(sevWarning, pw.file, guard)
  # (unfolding the roles or the set-up is no reason to measure again)
  var measured = params
  measured.rolesOpen = pw.params.rolesOpen
  (measured.setupOpen, measured.setupSet) = (pw.params.setupOpen, pw.params.setupSet)
  # A restored pick can change display options while it waits for its file or edits.
  let changed = pw.restore == srNone and measured != pw.params
  let hundredWas = state.oneHundred
  var remembered = state.plotBook.toRemember(pw, cmd.plotParams, state.settings.plotOptions)
  pw.params = params
  if signature and state.inProject and keeps(cmd.origin):
    # what the user sets on a signature window is the project's vibrator QC profile: one
    # configuration, which a QC run reads (no separate button). Only the settings this
    # change touched are written; the rest of the stored profile stays as it is
    let now = state.vibProfileOf(pw)
    if now != profileHad: state.keepVibProfile(profileHad, now)
  elif signature and not state.inProject and keeps(cmd.origin):
    # without a project the one 100 % force is kept for this run the same way (never saved),
    # so a window moved to another sweep has it too
    let now = state.vibProfileOf(pw)
    if now != profileHad:
      state.sessionHundreds = merged(state.sessionHundreds, profileHad, now)
  elif pw.view == avVibrator and state.inProject and keeps(cmd.origin) and
      state.vibConverter(pw):
    # a converter's window: the switch, the weights its made ground force is formed with and that
    # signal's own 100 % force are the project's one set (the folder QC's); nothing else of the
    # window is written once the project has a profile
    func same(x, y: float64): bool = x == y or (x.isNaN and y.isNaN)
    let (hadReaction, hadPlate, hadHundred, hadJudge) = madeHad
    let reactionMoved = not same(hadReaction, pw.params.reactionMassKg)
    let plateMoved = not same(hadPlate, pw.params.baseplateMassKg)
    let hundredMoved = not same(hadHundred, pw.params.forceHundredWeighted)
    let judgeMoved = hadJudge != pw.params.roles.judge
    if reactionMoved or plateMoved or hundredMoved or judgeMoved:
      let stored = state.project.doc.vibProfile
      var next = stored
      if not state.project.doc.hasVibProfile:
        # the first profile: the window's settings as it shows them (its limits, statistics
        # window, harmonics...), so the folder QC uses what the user was looking at. A SEG-Y
        # window's 100 % force of the recorded ground force and its drive level are in that
        # file's terms, not a signature file's: left unset
        next = state.vibProfileOf(pw)
        (next.forceHundredPct, next.forceHundredUnit, next.targetPct) = (NaN, "", NaN)
        (next.hundredHow, next.hundredAtPct) = (hhTyped, NaN)
      else:
        if reactionMoved or plateMoved:
          # the two weights are one pair: the one changed here, the other as the profile holds
          # it (another window may have changed it since this one opened), and this window then
          # shows the pair kept. Open windows are not refreshed when the profile changes
          if reactionMoved or stored.madeReactionKg.isNaN:
            next.madeReactionKg = pw.params.reactionMassKg
          if plateMoved or stored.madeBaseplateKg.isNaN:
            next.madeBaseplateKg = pw.params.baseplateMassKg
          (pw.params.reactionMassKg, pw.params.baseplateMassKg) = (next.madeReactionKg,
            next.madeBaseplateKg)
        if hundredMoved: next.forceHundredWeighted = pw.params.forceHundredWeighted
        if judgeMoved: next.judge = pw.params.roles.judge
      state.keepVibProfile(stored, next)
  # what the user set becomes what a new window of the kind opens with
  # (a signature file's typed 100 % force belongs to its window: never remembered for the kind)
  # (nor its drive level: a new window of a signature file opens with none typed)
  if signature:
    remembered.forceHundredPct = state.settings.plotOptions.vibrator.forceHundredPct
    remembered.targetPct = state.settings.plotOptions.vibrator.targetPct
  if pw.view.hasOptions and
      state.settings.plotOptions.applied(pw.view, remembered) != remembered:
    state.change(cmd.origin, x):
      x.plotOptions.remember(pw.view, remembered)
  state.setFrozen(w, cmd.plotFrozen)
  if changed and not pw.waitsToAsk and not state.askPlot(w):
    state.log.add(sevWarning, "New plot", "The file of " & pw.title & " is not open any " &
      "more, or busy: it shows what it had.")
  if not sameHundred(hundredWas, state.oneHundred):
    # the one 100 % force changed: every other window on a signature file uses it at once
    state.reseedHundreds(w)


proc blockPlot(state: var AppState; w, i: int; problem: string; awaiting = false) =
  ## The window stays open and says `problem`; nothing is asked. `awaiting`:
  ## it has no trace yet and `problem` says what to click (an empty state).
  template pw: untyped = state.plots[w]
  if not state.analysisReader.isNil: state.analysisReader.cancel(pw.id)
  let name = if i >= 0: state.sessions[i].name else: ""
  if pw.result.problem == problem and pw.result.awaiting == awaiting and pw.traces.len == 0 and
      not pw.waiting and pw.file == name:
    return
  pw.waiting = false
  pw.traces.setLen 0
  pw.file = name
  pw.path = ""
  pw.record = ""
  pw.result = AnalysisResult(view: pw.view, problem: problem, awaiting: awaiting)
  pw.since = state.plotGen + 1
  inc pw.revision

proc holdPlotCursor*(state: var AppState; cmd: Command) =
  ## `ckPlotCursor`: where an analysis window's cursor is held (by its
  ## keys, or an agent); let go (`held` false), it follows the pointer.
  let w = state.findPlot(cmd.plot)
  if w < 0:
    state.ignore(cmd, "there is no plot window " & $cmd.plot)
    return
  state.plots[w].cursor = cmd.plotCursor
  state.plots[w].cursorOn = cmd.plotCursorOn
  inc state.plots[w].revision

proc closePlot*(state: var AppState; cmd: Command) =
  ## `ckClosePlot`: the window goes, its work with it.
  let w = state.findPlot(cmd.plot)
  if w < 0:
    state.ignore(cmd, "there is no plot window " & $cmd.plot)
    return
  if not state.analysisReader.isNil: state.analysisReader.cancel(cmd.plot)
  var files: seq[SessionId] = @[]
  var mentioned: seq[int] = @[]
  if state.plots[w].traces.len > 0: mentioned.add state.plots[w].traces[0]
  for t in mentioned:
    let i = state.findTrace(t)
    if i >= 0: files.add state.sessions[i].id
  state.plots.delete w
  # a file kept open for it alone, which no plot shows, goes with it
  for f in files:
    if not state.panels.anyIt(it.layers.anyIt(it.shows(f))) and not state.plotsUse(f) and
        not state.spectraUse(f):
      let i = state.findSession(f)
      if i >= 0: state.closeSession(i, quiet = true)

proc takeAnalysis*(state: var AppState; m: sink Msg) =
  ## Takes the numbers and reference together for a still open window showing an older answer.
  ## The first answer asked for after a deletion clears its notice, whatever reference it used.
  let w = state.findPlot(m.analysis.id)
  if w >= 0 and m.analysis.gen >= state.plots[w].since and
      m.analysis.gen <= state.plots[w].asked and m.analysis.gen > state.plots[w].result.gen:
    template pw: untyped = state.plots[w]
    pw.waiting = m.analysis.gen < pw.asked
    pw.result = move m.analysis
    if pw.result.gen > pw.goneGen: pw.goneNote = ""
    inc pw.revision
    if pw.result.warning.len > 0 and pw.result.problem.len == 0 and pw.traces.len > 0:
      # said in Messages once for the file, not at every redraw of the window
      let i = state.findTrace(pw.traces[0])
      if i >= 0:
        let key = state.sessions[i].path & "\n" & pw.result.warning
        if key notin state.unmatched:
          state.unmatched.incl key
          state.log.add(sevWarning, state.sessions[i].name,
            state.sessions[i].name & ": " & pw.result.warning.replace("\n", "; ") & ".")

proc gatherFile(state: AppState; k, i: int): seq[int] =
  ## The gather's traces in file order, auxiliary ones included.
  result = @[]
  if state.panels[k].layers.len == 0: return
  let s = state.sessions[i]
  let g = state.panels[k].layers[0].source.gather
  if g in 0 ..< s.gathers.len:
    for t in s.gathers[g].traces: result.add t

func recordHasAux(state: AppState; k, i: int): bool =
  ## Whether the record on show has an auxiliary trace (a pilot, a time break).
  let s = state.sessions[i]
  let f = s.filePtr
  if state.panels[k].layers.len == 0: return false
  let g = state.panels[k].layers[0].source.gather
  if g notin 0 ..< s.gathers.len: return false
  for t in s.gathers[g].traces:
    if t in 0 ..< f[].len and not isSeismic(f[].index, t): return true
  false

proc firstSweep(state: AppState; k, i: int): int =
  ## The record's sweep (trace code 6), else its first auxiliary trace; -1
  ## for none. The keys are the file's, already read.
  result = -1
  let s = state.sessions[i]
  let f = s.filePtr
  if state.panels[k].layers.len == 0: return
  let g = state.panels[k].layers[0].source.gather
  if g notin 0 ..< s.gathers.len: return
  var aux = -1
  for t in s.gathers[g].traces:
    if t in 0 ..< f[].len and not isSeismic(f[].index, t):
      if aux < 0: aux = t
      if f[].traceKeys(t).traceCode == SweepTraceCode: return t
  result = aux

proc selectedHere(state: AppState; i: int; order: openArray[int]): seq[int] =
  ## Selected traces of the record `order` lists, in that order.
  result = @[]
  if not state.selection.anySelected: return
  let base = state.sessions[i].base
  for t in order:
    if base + t in state.selection.selected: result.add t

proc noReferenceWords(s: Session): string =
  ## Which reference a record lacks: a signature file or a converter's SEG-Y has no recorded
  ## reference, a seismic record has no aux reference.
  "this record has no " & (if s.holdsRecordedReference: "recorded reference" else: "aux reference")

proc defaultOf(state: AppState; view: AnalysisView; k, i: int; order: seq[int]):
    (seq[int], string) =
  ## What `view` shows of the record with no selection, and why it cannot
  ## when the record has nothing for it.
  case view
  of avEnvelope:
    if order.len == 0: return (@[], "the plot shows no trace")
    (@[order[0]], "")
  of avSpectrogram, avCorrelation, avOrientation:
    if order.len == 0: return (@[], "the plot shows no trace")
    var traces = order
    state.shapeOpened(view, i, traces)
    (traces, "")
  of avVibrator:
    let pilot = state.firstSweep(k, i)
    if pilot < 0: return (@[], noReferenceWords(state.sessions[i]))
    var traces = @[pilot]
    state.shapeOpened(avVibrator, i, traces)
    (traces, "")
  of avFk:
    var seismic: seq[int] = @[]
    let s = state.sessions[i]
    let f = s.filePtr
    let src = if order.len > 0: order else: state.gatherFile(k, i)
    for t in src:
      if t in 0 ..< f[].len and isSeismic(f[].index, t): seismic.add t
    if seismic.len < MinFkTraces:
      return (@[], "an f-k needs " & $MinFkTraces & " traces at least; this record has " &
        $seismic.len)
    if seismic.len > MaxPlotTraces: seismic.setLen MaxPlotTraces
    (seismic, "")

proc followFilters(state: var AppState; w, k: int) =
  ## Window `plots[w]`, not frozen, follows the plot's filters and the kills
  ## of the traces it already shows, and a reversal of one of them or
  ## reverse-all. `sameFollow` is the spectrum windows' comparison. A
  ## correlation's reference is the chosen one, followed in `followPlots`.
  template pw: untyped = state.plots[w]
  let i = state.findTrace(if pw.traces.len > 0: pw.traces[0] else: -1)
  if i < 0 or state.panels[k].layers.len == 0: return
  if pw.view in {avCorrelation, avEnvelope} and state.pilotFollowKey(w) != pw.pilotKey:
    # the pilot of the record was reversed, killed or given a filter of its own
    if state.askPlot(w): return
  let pr = spectrumFilters(state.panels[k])
  let s = state.sessions[i]
  var fileTraces: seq[int] = @[]
  for t in pw.traces:
    if t in s: fileTraces.add t - s.base
  let e = state.editsAt(s.path)
  var killed = state.killedOf(i, e, fileTraces)
  killed.sort()
  let ownMoved = state.editsStamp(e) != pw.editsSeen and
    ownKeyOf(e, fileTraces, state.rulesRevision) != pw.ownKey
  let now = LiveKey(session: s.id, traces: fileTraces, processing: pr, killed: killed)
  let was = LiveKey(session: s.id, traces: fileTraces, processing: pw.processing,
    killed: pw.killed)
  if not sameFollow(now, was) or ownMoved:
    let kept = pw.processing
    pw.processing = pr
    if state.askPlot(w): pw.filters = filtersText(pr)
    else: pw.processing = kept
  elif state.editsStamp(e) != pw.editsSeen:
    pw.editsSeen = state.editsStamp(e)

proc repick(state: var AppState; w, k, i: int): bool =
  ## Chooses window `plots[w]`'s traces again from the plot (the selection,
  ## else what the view shows with none) and asks; true when that replaced
  ## the filter follow. A record that cannot feed the view is said, and the
  ## window stays open.
  let view = state.plots[w].view
  let order = state.gatherOrder(k, i)
  var seed = if view == avOrientation: newSeq[int]() else: state.selectedHere(i, order)
  var problem = ""
  if seed.len == 0:
    (seed, problem) = state.defaultOf(view, k, i, order)
  else:
    state.shapeOpened(view, i, seed)
    if view == avVibrator and not state.recordHasAux(k, i):
      problem = noReferenceWords(state.sessions[i])
    elif view == avFk and seed.len < MinFkTraces:
      problem = "an f-k needs " & $MinFkTraces & " traces at least; this record has " &
        $seed.len
  if problem.len > 0 or seed.len == 0:
    if problem.len == 0: problem = "the plot shows no trace"
    state.stampPick(w, k, i)
    state.blockPlot(w, i, problem)
    return true
  let s = state.sessions[i]
  if view == avVibrator:
    # a `.vib` window judging set A keeps to it as it follows; any other file is set B's
    if s.signature.kind != sgVib: state.plots[w].params.accelSet = asB
    seed = s.accelSetTraces(seed, state.plots[w].params.accelSet)
  var ids: seq[int] = @[]
  for t in seed: ids.add t + s.base
  template pw: untyped = state.plots[w]
  let pr = spectrumFilters(state.panels[k])
  if ids == pw.traces and pr == pw.processing:
    state.stampPick(w, k, i)
    return false
  let kept = pw.processing
  let oldTraces = pw.traces
  let oldFirst = pw.first
  let oldFile = pw.file
  let oldRecord = pw.record
  let oldRoles = pw.params.roles
  let oldTyped = (pw.params.targetPct, pw.params.forceHundredPct, pw.params.forceHundredUnit)
  let oldAt = if oldTraces.len > 0: state.findTrace(oldTraces[0]) else: -1
  let wasSignature = oldAt >= 0 and state.sessions[oldAt].isSignature
  pw.file = s.name
  pw.record = s.recordText(seed[0])
  pw.traces = ids
  if view == avVibrator:
    pw.params.roles = state.rolesOf(s, seed, oldRoles, s.name, pw.params.accelSet)
    if s.isSignature != wasSignature:
      # from another kind of file to a signature file, or back: the drive level and the 100 %
      # force are those a window of the new kind opens with (a signature file's: none typed,
      # then the one 100 % force of the project, else of this run)
      let kind = state.settings.plotOptions.vibrator
      pw.params.forceHundredPct = if s.isSignature: NaN else: kind.forceHundredPct
      pw.params.forceHundredUnit = ""
      pw.params.targetPct = if s.isSignature: NaN else: kind.targetPct
      if s.isSignature and state.hasVibProfileInEffect:
        pw.params.seedHundred(state.vibProfileInEffect)
        pw.params.targetPct = state.vibProfileInEffect.targetPct
      elif s.isSignature and not state.inProject:
        pw.params.seedHundred(state.sessionHundreds, fromProject = false)
    elif s.isSignature and oldAt >= 0:
      # another sweep, of any vibrator: the one 100 % force of the project's profile, else of
      # this run, whatever vibrator it was set on (it may have been set since the window opened)
      if state.hasVibProfileInEffect:
        pw.params.seedHundred(state.vibProfileInEffect)
      elif not state.inProject:
        pw.params.seedHundred(state.sessionHundreds, fromProject = false)
  pw.first = seed[0]
  pw.processing = pr
  if state.askPlot(w):
    pw.filters = filtersText(pr)
    state.stampPick(w, k, i)
    if oldRoles.source == rsHand and oldRoles.handFile != s.name and
        pw.params.roles.source == rsCodes:
      state.log.add(sevInfo, s.name, "The vibrator signature's roles are taken from this " &
        "file's trace identification codes; the roles chosen on " & oldRoles.handFile &
        " do not apply here.")
    return true
  pw.processing = kept
  pw.traces = oldTraces
  pw.first = oldFirst
  pw.file = oldFile
  pw.record = oldRecord
  pw.params.roles = oldRoles
  (pw.params.targetPct, pw.params.forceHundredPct, pw.params.forceHundredUnit) = oldTyped
  false

proc filesHeldByFollow*(state: AppState): seq[SessionId] =
  ## Files an unfrozen window still shows, taken before it follows, so one
  ## it follows away from can be closed.
  result = @[]
  for w in state.plots:
    if not w.frozen and w.traces.len > 0:
      let i = state.findTrace(w.traces[0])
      if i >= 0: result.add state.sessions[i].id
  for w in state.spectra:
    if not w.frozen and w.traces.len > 0:
      let i = state.findTrace(w.traces[0])
      if i >= 0: result.add state.sessions[i].id

proc releaseFollowed*(state: var AppState; before: seq[SessionId]) =
  ## A file an unfrozen window has followed away from, which no panel shows
  ## and no window still uses, is closed.
  for id in before:
    if state.findSession(id) >= 0 and not state.panels.anyIt(it.layers.anyIt(it.shows(id))) and
        not state.plotsUse(id) and not state.spectraUse(id):
      let i = state.findSession(id)
      if i >= 0: state.closeSession(i, quiet = true)

func spectrumMoved(state: AppState; w, k, i: int): bool =
  ## Whether the plot's choice of traces moved on since FFT window
  ## `spectra[w]` last followed it.
  template sw: untyped = state.spectra[w]
  template p: untyped = state.panels[k]
  let gather = if p.layers.len > 0: p.layers[0].source.gather else: -1
  sw.pickSession != int(state.sessions[i].id) or sw.pickGather != gather or
    sw.pickSelected != state.selection.selectedRevision or sw.pickOrder != p.orderGen or
    sw.pickSource != p.sourceGen or sw.pickShown != p.shown.len

proc blockSpectrum(state: var AppState; w, i: int; problem: string) =
  ## The FFT window stays open and says `problem`; nothing is asked.
  template sw: untyped = state.spectra[w]
  if not state.spectrumReader.isNil: state.spectrumReader.cancel(sw.id)
  let name = if i >= 0: state.sessions[i].name else: ""
  if sw.spectrum.problem == problem and sw.traces.len == 0 and not sw.waiting and sw.file == name:
    return
  sw.waiting = false
  sw.traces.setLen 0
  sw.file = name
  sw.path = ""
  sw.record = ""
  sw.chosen = soNothing
  sw.spectrum = Spectrum(problem: problem)
  sw.since = state.spectrumGen + 1
  inc sw.revision

func timeNow(state: AppState; w, k: int): (float64, float64) =
  ## The time window FFT window `spectra[w]` follows, when it shows the
  ## plot's visible time; both NaN for the whole trace.
  template sw: untyped = state.spectra[w]
  let view = state.panels[k].view.timeMs
  if sw.display.time == stVisible and view.hi > view.lo: (view.lo, view.hi)
  else: (NaN, NaN)

proc followSpectrumFilters(state: var AppState; w, k: int) =
  ## FFT window `spectra[w]`, not frozen, follows the plot's filters and the
  ## kills of the traces it already shows, and the plot's visible time when
  ## that is what it shows. `sameFollow` is the comparison.
  template sw: untyped = state.spectra[w]
  if state.panels[k].layers.len == 0 or sw.traces.len == 0: return
  let pr = spectrumFilters(state.panels[k])
  let revision = state.killedNow(sw).revision
  var ownMoved = false
  var fileTraces: seq[int] = @[]
  var killed: seq[int] = @[]
  let i = state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1)
  if i >= 0:
    let s = state.sessions[i]
    for t in sw.traces:
      if t in s: fileTraces.add t - s.base
    killed = state.killedOf(i, state.editsAt(s.path), fileTraces)
    killed.sort()
    if revision != sw.editsSeen:
      ownMoved = ownKeyOf(state.editsAt(s.path), fileTraces, state.rulesRevision) != sw.ownKey
  else:
    killed = sw.killed
  var timeMoved = false
  let window = state.timeNow(w, k)
  if not window[0].isNaN and (sw.visibleMs.lo != window[0] or sw.visibleMs.hi != window[1]):
    sw.visibleMs = Span(lo: window[0], hi: window[1])
    sw.axisT0Ms = state.axisT0Of(k)
    timeMoved = true
  let now = LiveKey(session: if i >= 0: state.sessions[i].id else: NoSession,
    traces: fileTraces, processing: pr, killed: killed)
  let was = LiveKey(session: now.session, traces: fileTraces, processing: sw.processing,
    killed: sw.killed)
  if not sameFollow(now, was) or ownMoved or timeMoved:
    let kept = sw.processing
    sw.processing = pr
    if not state.askAgain(w): sw.processing = kept # `askSpectrum` says the filters
  elif revision != sw.editsSeen:
    sw.editsSeen = revision

proc repickSpectrum(state: var AppState; w, k, i: int): bool =
  ## Chooses FFT window `spectra[w]`'s traces again from the plot (the
  ## selection in the record, else the traces in view) and asks; true when
  ## that replaced the filter follow. A record with nothing to show is said,
  ## and the window stays open.
  let (fileTraces, chosen, count) = state.liveTraces(k, i)
  if fileTraces.len == 0:
    state.stampSpectrum(w, k, i)
    state.blockSpectrum(w, i, "the plot shows no trace")
    return true
  let s = state.sessions[i]
  var ids = newSeq[int](fileTraces.len)
  for n, t in fileTraces: ids[n] = t + s.base
  template sw: untyped = state.spectra[w]
  let pr = spectrumFilters(state.panels[k])
  let window = state.timeNow(w, k)
  let timeSame = window[0].isNaN or
    (sw.visibleMs.lo == window[0] and sw.visibleMs.hi == window[1])
  if ids == sw.traces and pr == sw.processing and timeSame:
    state.stampSpectrum(w, k, i)
    return false
  let kept = sw.processing
  let oldTraces = sw.traces
  let oldFirst = sw.first
  let oldFile = sw.file
  let oldRecord = sw.record
  let oldChosen = sw.chosen
  let oldCount = sw.chosenCount
  let oldVisible = sw.visibleMs
  sw.file = s.name
  sw.record = s.recordText(fileTraces[0])
  sw.traces = ids
  sw.first = fileTraces[0]
  sw.chosen = chosen
  sw.chosenCount = count
  sw.processing = pr
  let oldAxis = sw.axisT0Ms
  if not window[0].isNaN:
    sw.visibleMs = Span(lo: window[0], hi: window[1])
    sw.axisT0Ms = state.axisT0Of(k)
  if state.askAgain(w):
    state.stampSpectrum(w, k, i)
    return true
  sw.processing = kept
  sw.traces = oldTraces
  sw.first = oldFirst
  sw.file = oldFile
  sw.record = oldRecord
  sw.chosen = oldChosen
  sw.chosenCount = oldCount
  sw.visibleMs = oldVisible
  sw.axisT0Ms = oldAxis
  false

proc followSpectra(state: var AppState) =
  ## After every change: each FFT window not frozen follows the Seismic plot
  ## it was opened from, by the same pick as a New plot window. Opened on
  ## chosen traces, it keeps those until that pick changes. Then the
  ## selection in the record on show wins; with none, the traces in view.
  ## Frozen, it keeps the traces and the file it had. While the plot shows no
  ## file, only a window with no curves is emptied and says so.
  for w in 0 ..< state.spectra.len:
    template sw: untyped = state.spectra[w]
    if sw.id != LiveSpectrum and not sw.frozen:
      let k = state.findPanel(sw.panel)
      if k >= 0 and state.panels[k].layers.len > 0:
        let i = state.shownFile(k)
        if i < 0:
          if sw.spectrum.raw.len == 0: state.blockSpectrum(w, -1, "the plot shows no file")
        elif sw.heldOpen and not state.spectrumMoved(w, k, i):
          state.followSpectrumFilters(w, k)
        else:
          sw.heldOpen = false
          if not state.repickSpectrum(w, k, i): state.followSpectrumFilters(w, k)

proc followPlots*(state: var AppState) =
  ## After every change: each New plot window not frozen follows the Seismic
  ## plot it was opened from, by the spectrum windows' follow (`sameFollow`),
  ## and each FFT window does the same (`followSpectra`). The selection in
  ## the record on show wins; with none, the view's own traces of that
  ## record. A new file is followed. Frozen, a window keeps the traces and
  ## the file it had. Filters and kills of the traces it shows are followed
  ## too, unless a repick already asked. A file followed away from is closed
  ## by the caller (`releaseFollowed`), once both have followed.
  ## Once a window's file is closed, its curves and their reference name stay on display.
  ## A change of the project's reference choice gives an empty window the missing-file reason.
  ## A carried window that still needs a request retries while the old file closes.
  state.followSpectra()
  for w in 0 ..< state.plots.len:
    template pw: untyped = state.plots[w]
    let k = state.findPanel(pw.panel)
    let orderReady = k < 0 or
      (state.panels[k].laidOut and state.panels[k].shown.len == state.panels[k].layout.traces)
    # The fallback gather order could cause a second ask once the panel's order arrives.
    if not pw.frozen and (not pw.waitsToAsk or orderReady):
      if pw.view in {avCorrelation, avEnvelope, avVibrator} and
          (pw.archiveSeen != state.chosenReference or pw.archiveRev != state.refsRev):
        if not state.fileClosed(pw):
          discard state.askPlot(w)
        elif pw.archiveSeen != state.chosenReference and pw.result.plots.len == 0:
          state.showReferenceProblem(w, NoFilePilot, "")
      if k >= 0 and state.panels[k].layers.len > 0:
        let i = state.shownFile(k)
        if i >= 0:
          if state.pickChanged(w, k, i):
            if not state.repick(w, k, i): state.followFilters(w, k)
          else:
            state.followFilters(w, k)
      if pw.waitsToAsk: discard state.askPlot(w)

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
  if i < 0 or not state.panels[k].laidOut or state.panels[k].shown.len == 0:
    state.ignore(cmd, "the plot shows no trace to step through")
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
