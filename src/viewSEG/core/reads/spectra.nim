## Spectrum windows, the filters a plot shows, the traces a following spectrum
## is of and how they are spread over it, and the edit keys a spectrum is asked
## again for. Writers stay in `core/state`.

import std/importutils
import std/[algorithm, math]
import parseSEG
import ../[edits, panels, processing, selection, session, spectra, spectrumreader, viewport]
import ../appstate

privateAccess(AppState)
privateAccess(LiveKey)

func spectraUse*(state: AppState; file: SessionId): bool =
  ## Whether a spectrum window is of traces of open file `file`: then
  ## showing another file in the plot keeps it open (a frozen one, or one
  ## not yet followed onto the new file).
  let i = state.findSession(file)
  if i < 0: return false
  let s = state.sessions[i]
  for w in state.spectra:
    if w.traces.len > 0 and w.traces[0] in s: return true
  false

proc spectrumAsked*(state: AppState): tuple[path: string; session: int] =
  ## The path and session of the newest spectrum request; ("", -1) when none
  ## was asked, or the reader was never started.
  if state.spectrumReader.isNil: return ("", -1)
  state.spectrumReader.asked

func spectrumFilters*(p: Panel): Processing =
  ## The filters a spectrum of `p`'s traces is processed with: its layer
  ## 0's, shown raw or not (the two curves compare), with whether its
  ## auxiliary traces go through them. The spectrum's reader makes them for
  ## the traces' own interval.
  result = p.layers[0].processing
  result.raw = false

func shownKinds*(state: AppState; p: Panel): (int, int) =
  ## The seismic and the auxiliary traces `p` shows: its positions, so as
  ## its reader laid them out (the trace filter, killed traces hidden);
  ## (0, 0) while it is not laid out or shows no file. Reads the file's
  ## index only.
  result = (0, 0)
  if p.layers.len > 0 and p.laidOut and p.shown.len == p.layout.traces:
    let i = state.findSession(p.layers[0].source.file)
    if i >= 0:
      let f = state.sessions[i].filePtr
      for t in p.shown:
        if t in 0 ..< f[].len:
          if isSeismic(f[].index, t): inc result[0] else: inc result[1]

func filterReach*(state: AppState; p: Panel): FilterReach =
  ## Which of the traces `p` shows its filters reach (`Processing.reach`):
  ## `frNoTrace` when they are all auxiliary and the Aux toggle is off.
  if p.layers.len == 0: return frNone
  let (seismic, aux) = state.shownKinds(p)
  p.layers[0].processing.reach(seismic, aux)

func filtersText*(pr: Processing): string =
  ## `pr` in words; "" for no filter.
  if pr.hasFilters: pr.describe else: ""

func editsStamp*(state: AppState; e: FileEdits): int =
  ## What a window compares to see that the edits or the project's trace rules moved: the
  ## file's edits' revision with the rules' revision above it.
  e.revision + (state.rulesRevision shl 32)

func ownKeyOf*(e: FileEdits; traces: openArray[int]; rulesRev = 0): string =
  ## The own filters of `traces`, which of them are reversed on their own,
  ## their time shifts, and whether every trace is reversed, as a key: a
  ## change of one asks a spectrum or an analysis again. Reverse-all is one
  ## mark, not a list of every trace.
  if e.allReversed: result.add "all;"
  if rulesRev > 0: result.add "rules:" & $rulesRev & ";" # (a rule's edit is not in `e`)
  for t in traces:
    let (has, f) = e.ownOf(t)
    if has: result.add $t & ":" & $f.place & ":" & $f.spec & ";"
    if e.has(teReversed, t): result.add $t & ":r;"
    if e.has(teExcluded, t): result.add $t & ":e;"
    let ms = e.shiftOf(t)
    if ms != 0.0: result.add $t & ":s:" & $ms & ";"

func pilotKeyOf*(e: FileEdits; trace: int): string =
  ## What a pilot taken by a rule depends on in its trace's edits: its own reversal
  ## and its time shift, nothing the plot decides.
  if e.has(teReversed, trace): result.add "r;"
  let ms = e.shiftOf(trace)
  if ms != 0.0: result.add "s:" & $ms & ";"

func spanOf*(traces: openArray[int]): Slice[int] =
  ## The smallest range holding `traces` (empty for none).
  if traces.len == 0: return 0 .. -1
  result = traces[0] .. traces[0]
  for t in traces:
    if t < result.a: result.a = t
    if t > result.b: result.b = t

func shiftsOfTraces*(e: FileEdits; traces: openArray[int]): seq[ShiftEntry] =
  ## The time shifts of `traces`, ascending. Empty when none is shifted.
  if traces.len == 0: return
  let span = spanOf(traces)
  for s in e.shiftsIn(span):
    if s.trace in traces: result.add s

func axisT0Of*(state: AppState; k: int): float64 =
  ## The time of sample 0 on the time axis of `panels[k]` (NaN until it is laid out).
  if k >= 0 and state.panels[k].laidOut: state.panels[k].layout.t0Ms else: NaN

func spread*(list: var seq[int]; samples: int) =
  ## `list` (ascending) cut to the traces a spectrum takes of traces of
  ## `samples` samples (`spectrumTraces`), spread evenly over it.
  let most = spectrumTraces(samples)
  if list.len > most:
    var kept = newSeq[int]()
    for j in evenly(list.len, most): kept.add list[j]
    list = kept

func liveTraces*(state: AppState; k, i: int): (seq[int], SpectrumOf, int) =
  ## What a spectrum that follows the plot is of: the selected traces of the
  ## record `panels[k]` shows (`sessions[i]`), else the traces in its view;
  ## at most what a spectrum takes (`spectrumTraces`), spread evenly;
  ## indices in the file, ascending; and how many were chosen. A selection
  ## in another record is not this record's.
  template p: untyped = state.panels[k]
  let s = state.sessions[i]
  var list: seq[int]
  var chosen = soNothing
  if state.selection.anySelected:
    var order: seq[int] = @[]
    if p.shown.len > 0: order = p.shown
    elif p.layers.len > 0:
      let g = p.layers[0].source.gather
      if g in 0 ..< s.gathers.len:
        for t in s.gathers[g].traces: order.add t
    for t in order:
      if s.base + t in state.selection.selected: list.add t
    if list.len > 0: chosen = soSelection
  if list.len == 0 and p.laidOut and p.shown.len == p.layout.traces:
    let vis = visiblePositions(p.layout, p.view)
    for pos in vis: list.add p.shown[pos]
    if list.len > 0: chosen = soVisible
  list.sort()
  let count = list.len
  list.spread(p.layout.samples)
  (list, chosen, count)

func sameFollow*(a, b: LiveKey): bool =
  ## Whether two follow keys are the same request. A window whose time is
  ## not a number compares equal to another (both are the whole trace).
  a.session == b.session and a.traces == b.traces and a.processing == b.processing and
    a.killed == b.killed and a.own == b.own and
    (a.window == b.window or (a.window[0].isNaN and b.window[0].isNaN))
