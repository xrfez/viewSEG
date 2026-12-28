## The FFT windows, above `base`, which it imports.
##
## The FFT windows are asked of the spectrum reader, a thread started when first needed
## (`askSpectrum`, `askAgain`), opened, shown, followed and closed (`openSpectrum`,
## `showSpectrum`, `followSpectrum`, `closeSpectrum`), and their answers taken
## (`takeSpectrum`); the live one follows the main panel (`followLive`).

import std/[algorithm, importutils, math, sequtils, sets, tables, times]
import parseSEG
import ../[appstate, command, edits, firstbreaks, inbox, jobs, log, panels, pathlist, selection,
  session, settings, spectra, spectrumreader, stationmoves, tiles, tracerules]
from ../reads/files import editsAt, recordText, traceKilled, traceRules
from ../reads/panels import findSpectrum
from ../reads/spectra import axisT0Of, editsStamp, filtersText, liveTraces, ownKeyOf, sameFollow,
  shiftsOfTraces, spanOf, spectrumFilters, spread
import base

privateAccess(AppState)
privateAccess(LiveKey)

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



proc askSpectrum*(state: var AppState; w: int; i: int; traces: seq[int];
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

proc followSpectra*(state: var AppState) =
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
