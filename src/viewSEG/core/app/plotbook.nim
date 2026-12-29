## Descriptions of the project's plot windows in layout.nif: the FFT and analysis
## windows, and the compare window's display options while it is open.

import std/[math, options, os]
import ../[analysis, compare, log, nif, plotoptions, processing, settingsnif, spectra, viewport]
from ../analysis/plotnames import MaxPlotTraces
from ../panels import MainPanel

const
  PlotsBytes = 256 * 1024
  MaxTraceRuns = 256
  WindowLimit = [MaxSpectrumWindows, MaxAnalysisWindows]
  PlotTags = ["fft", "plot"]
  PlotNames = ["FFT", "Analysis"]
  PlotSources = ["spectrum", "New plot"]
  ChosenNames: array[SpectrumOf, string] = ["nothing", "trace", "selection", "visible"]

type
  KeptPlotKind* = enum
    ## The independent ID ranges of the two kinds of project plot window.
    kpFft, kpAnalysis

  FrozenPick = object
    path, record: string
    runs: seq[Slice[int]]
    time: Span
    axisT0: Option[float64]
    chosen: SpectrumOf
    processing: Processing
    fkFrom, fkTo: Option[float64]

  KeptWindow = object
    id: int
    kind: KeptPlotKind
    display: SpectrumDisplay
    view: AnalysisView
    params: AnalysisParams
    fileReference: bool
    accelSet: Option[AccelSet]
    forces: ForceOwner
    frozen: FrozenPick

  PlotBook* = object
    ## The descriptions in a project's (plots) node.
    windows: seq[KeptWindow]
    compare: Option[CompareOptions] ## `some`: the compare window is open

  FrozenStamp = object
    active: bool
    path, record: string
    traces: seq[int]
    first: int
    processing: Processing
    chosen: SpectrumOf
    time: Span
    axisT0: float64

  WindowStamp = object
    id, revision: int
    kind: KeptPlotKind
    frozen: bool
    display: SpectrumDisplay
    view: AnalysisView
    params: AnalysisParams
    forces: ForceOwner
    held: FrozenStamp

  PlotBookState* = object
    ## The last derived book and the window settings it was derived from.
    book: PlotBook
    stamps: seq[WindowStamp]
    said: array[KeptPlotKind, set[1..max(MaxSpectrumWindows, MaxAnalysisWindows) + 1]]
    skipAtStart: bool

func len*(book: PlotBook): int {.inline.} =
  ## The number of window descriptions in the book, the compare window's included.
  book.windows.len + ord(book.compare.isSome)

func same(a, b: Option[CompareOptions]): bool =
  ## Equality in which a time that is not typed (NaN) equals itself.
  result = a.isSome == b.isSome
  if result and a.isSome:
    for x, y in fields(a.get, b.get):
      when x is float64:
        result = result and (x == y or (x.isNaN and y.isNaN))
      else:
        result = result and x == y

func `==`*(a, b: PlotBook): bool =
  ## Whether both books describe the same windows in the same order.
  a.windows == b.windows and same(a.compare, b.compare)

func hasFile(f: FrozenPick): bool {.inline.} = f.runs.len > 0

func usablePath(path: string): bool =
  path.isAbsolute and '\0' notin path

func finite(x: float64): bool {.inline.} = abs(x) < Inf

proc writeWindow(w: var NifWriter; window: KeptWindow) =
  w.open(PlotTags[ord(window.kind)])
  w.add int64(window.id)
  case window.kind
  of kpFft: w.spectrumDisplay("display", window.display)
  of kpAnalysis:
    w.open("view")
    w.add $window.view
    w.close()
    var options = window.params.optionsOf(window.view)
    options.vibrator.copyVibratorForce(VibratorOptions(targetPct: NaN))
    w.writePlotOptions(options, window.view)
    if window.view == avVibrator: w.writeVibratorForce(window.params)
    if window.fileReference:
      w.open("fileReference")
      w.ident "true"
      w.close()
    if window.accelSet.isSome:
      w.open("accelSet")
      w.ident $window.accelSet.get
      w.close()
    if window.forces == foSignature:
      w.open("forces")
      w.ident $window.forces
      w.close()
  let f = window.frozen
  if f.hasFile:
    w.open("frozen")
    w.open("file")
    w.add f.path
    w.close()
    w.open("record")
    w.add f.record
    w.close()
    if f.chosen != soNothing:
      w.open("chosen")
      w.ident ChosenNames[f.chosen]
      w.close()
    w.open("traces")
    for run in f.runs:
      w.add int64(run.a)
      w.add int64(run.b)
    w.close()
    if f.time.hi > f.time.lo:
      w.open("ms")
      w.add f.time.lo
      w.add f.time.hi
      if f.axisT0.isSome: w.add f.axisT0.get
      w.close()
    for (tag, value) in [("fromMs", f.fkFrom), ("toMs", f.fkTo)]:
      if value.isSome:
        w.open(tag)
        w.add value.get
        w.close()
    w.writeProcessing(f.processing, "filters")
    w.close()
  w.close()

proc writeCompare(w: var NifWriter; options: CompareOptions) =
  w.open("compare")
  w.compareDisplay("display", options)
  w.close()

proc writePlots*(w: var NifWriter; book: PlotBook) =
  ## Writes a (plots) node when the book has windows.
  if book.len > 0:
    w.open("plots")
    for window in book.windows: w.writeWindow(window)
    if book.compare.isSome: w.writeCompare(book.compare.get)
    w.close()

proc say(problems: var seq[string]; name: string; n: NifNode; text: string) =
  if problems.len < WordedProblems: problems.add name & " line " & $n.line & ": " & text
  else: problems.add ""

func readChosen(n: NifNode): SpectrumOf =
  if n.kids.len == 1:
    if n.kids[0].kind == nkIdent:
      for choice, name in ChosenNames:
        if n.kids[0].text == name: return choice

func identText(n: NifNode): string =
  if n.kids.len == 1:
    if n.kids[0].kind == nkIdent: result = n.kids[0].text

func atomText(n: NifNode): string =
  if n.kids.len == 1:
    if n.kids[0].kind == nkString: result = n.kids[0].text

func number(n: NifNode): float64 =
  case n.kind
  of nkInt: float64(n.intVal)
  of nkFloat: n.floatVal
  else: NaN

func readRuns(n: NifNode; kind: KeptPlotKind): seq[Slice[int]] =
  if n.kids.len in 2..MaxTraceRuns * 2 and n.kids.len mod 2 == 0:
    let limit = if kind == kpFft: MaxSpectrumTraces else: MaxPlotTraces
    var count = 0
    var last = -1'i64
    for i in countup(0, n.kids.high, 2):
      let a = n.kids[i]
      let b = n.kids[i + 1]
      if a.kind == nkInt and b.kind == nkInt:
        if a.intVal >= 0 and b.intVal >= a.intVal and b.intVal < int64(high(int)):
          if b.intVal - a.intVal < limit - count:
            if kind == kpFft:
              if a.intVal <= last: return @[]
            else:
              # Analysis runs are in display order and can run backwards from one to the next.
              for run in result:
                if a.intVal <= run.b and b.intVal >= run.a: return @[]
            result.add(int(a.intVal)..int(b.intVal))
            count += int(b.intVal - a.intVal) + 1
            last = b.intVal
          else:
            return @[]
        else:
          return @[]
      else:
        return @[]

func fkBound(n: NifNode): Option[float64] =
  if n.kids.len == 1:
    let x = n.kids[0].number
    if TimeMsRange.allows(x): result = some(x)

proc readFrozen(n: NifNode; name: string; window: KeptWindow;
    problems: var seq[string]): FrozenPick =
  let kind = window.kind
  let plot = PlotNames[ord(kind)]
  result = FrozenPick()
  for c in n.kids:
    if c.kind == nkTree:
      case c.tag
      of "file": result.path = c.atomText
      of "record": result.record = c.atomText
      of "chosen": result.chosen = readChosen(c)
      of "traces": result.runs = readRuns(c, kind)
      of "ms":
        if c.kids.len in 2..3:
          let lo = c.kids[0].number
          let hi = c.kids[1].number
          let axis = if c.kids.len == 3: c.kids[2].number else: NaN
          if lo.finite and hi.finite and hi > lo and (c.kids.len == 2 or axis.finite):
            result.time = Span(lo: lo, hi: hi)
            if axis.finite: result.axisT0 = some(axis)
          else:
            problems.say(name, c, "FFT time bounds are invalid; using the whole trace.")
        else:
          problems.say(name, c, "FFT time bounds are invalid; using the whole trace.")
      of "fromMs", "toMs":
        if kind == kpAnalysis and window.view == avFk:
          let bound = fkBound(c)
          if c.tag == "fromMs": result.fkFrom = bound
          else: result.fkTo = bound
          if bound.isNone:
            problems.say(name, c, "Invalid f-k time bound; using the trace's bound.")
        else:
          problems.say(name, c, "Unknown frozen " & plot & " setting; skipped.")
      of "filters": result.processing = readProcessing(c, name, Processing(), problems)
      else: problems.say(name, c, "Unknown frozen " & plot & " setting; skipped.")
    else:
      problems.say(name, c, "Unknown frozen " & plot & " setting; skipped.")
  if not result.path.usablePath or not result.hasFile:
    result = FrozenPick()
    problems.say(name, n, "Invalid frozen " & plot &
      " file or trace runs; the window follows the plot.")

func readAccelSet(n: NifNode): Option[AccelSet] =
  let name = n.identText
  for accelSet in AccelSet:
    if name == $accelSet: return some(accelSet)

func readView(n: NifNode): Option[AnalysisView] =
  let name = n.atomText
  for view in AnalysisView:
    if name == $view: return some(view)

proc readEntry(n: NifNode; name: string; kind: KeptPlotKind; id: int;
    problems: var seq[string]): Option[KeptWindow] =
  var window = KeptWindow(id: id, kind: kind)
  var view: Option[AnalysisView]
  var force: Option[AnalysisParams]
  if kind == kpAnalysis:
    for setting in n.kids:
      if setting.isTree("view"): view = readView(setting)
  if kind == kpFft or view.isSome:
    window.view = view.get(avSpectrogram)
    for i in 1..<n.kids.len:
      let setting = n.kids[i]
      if setting.isTree("frozen"):
        window.frozen = readFrozen(setting, name, window, problems)
      elif kind == kpFft and setting.isTree("display"):
        window.display = readSpectrumDisplay(setting, name, problems)
      elif kind == kpAnalysis and setting.isTree("options"):
        let opts = readPlotOptions(setting, name, window.view, problems)
        window.params = opts.applied(window.view, AnalysisParams())
      elif window.view == avVibrator and setting.isTree("force"):
        force = some(readVibratorForce(setting, name, problems))
      elif window.view in {avCorrelation, avEnvelope} and setting.isTree("fileReference") and
          setting.identText in ["true", "false"]:
        window.fileReference = setting.identText == "true"
      elif window.view == avVibrator and setting.isTree("accelSet") and
          setting.readAccelSet.isSome:
        window.accelSet = setting.readAccelSet
      elif window.view == avVibrator and setting.isTree("forces") and
          setting.identText == $foSignature:
        window.forces = foSignature
      elif not (kind == kpAnalysis and setting.isTree("view")):
        problems.say(name, setting, "Unknown " & PlotNames[ord(kind)] & " window setting; skipped.")
    if force.isSome:
      window.params.copyVibratorForce(force.get)
    elif window.forces == foSignature:
      # The shared options of older layouts did not carry a sweep's own force.
      window.params.copyVibratorForce(EmptySweepForce)
    result = some(window)
  else:
    problems.say(name, n, "An analysis window needs a known view; skipped.")

proc readCompare(n: NifNode; name: string; problems: var seq[string]): CompareOptions =
  result = CompareOptions()
  for setting in n.kids:
    if setting.isTree("display"):
      result = readCompareDisplay(setting, name, problems)
    else:
      problems.say(name, setting, "Unknown compare window setting; skipped.")

proc readPlots*(n: NifNode; name: string; problems: var seq[string]): PlotBook {.raises: [].} =
  ## Reads up to 32 windows of each kind, and the compare window, from a (plots)
  ## node of up to 256 KiB.
  ## Invalid entries are skipped and recoverable problems are appended to `problems`.
  if n.isTree("plots"):
    var w = initNifWriter(breakDepth = -1)
    w.open("plots")
    let mark = w.text.len - "(plots)".len # count the closing parenthesis too
    for c in n.kids:
      w.add c
      if w.text.len - mark > PlotsBytes:
        problems.say(name, n, "(plots) is over 256 KiB; its windows are skipped.")
        return PlotBook()
    w.close()
    var ids: typeof(default(PlotBookState).said)
    for c in n.kids:
      if c.isTree("fft") or c.isTree("plot"):
        let kind = if c.tag == "fft": kpFft else: kpAnalysis
        let plot = PlotNames[ord(kind)]
        let limit = WindowLimit[ord(kind)]
        if c.kids.len == 0:
          problems.say(name, c, plot & " window needs an id; skipped.")
        else:
          let id = c.kids[0]
          if id.kind != nkInt:
            problems.say(name, c, plot & " window needs a whole-number id; skipped.")
          elif id.intVal notin 1..limit + 1:
            problems.say(name, c, plot & " window id " & $id.intVal & " is out of range; skipped.")
          elif int(id.intVal) in ids[kind]:
            problems.say(name, c, plot & " window id " & $id.intVal & " is repeated; skipped.")
          elif ids[kind].card == limit:
            problems.say(name, c, "More than " & $limit & " " & plot & " windows; skipped.")
          else:
            let number = int(id.intVal)
            let passed = readEntry(c, name, kind, number, problems)
            if passed.isSome:
              ids[kind].incl number
              result.windows.add passed.get
      elif c.isTree("compare"):
        if result.compare.isSome:
          problems.say(name, c, "The compare window is repeated; skipped.")
        else:
          result.compare = some(readCompare(c, name, problems))
      else:
        problems.say(name, c, "Unknown kind of plot window; skipped.")

func kindOf(w: SpectrumWindow): KeptPlotKind {.inline.} = kpFft
func kindOf(w: AnalysisWindow): KeptPlotKind {.inline.} = kpAnalysis

func entry(book: PlotBook; kind: KeptPlotKind; id: int): int =
  for i, window in book.windows:
    if window.kind == kind and window.id == id: return i
  result = -1

func keptFrozen[W: SpectrumWindow | AnalysisWindow](w: W; old: PlotBook): FrozenPick =
  if w.restore != srNone:
    let i = old.entry(w.kindOf, w.id)
    if i >= 0:
      result = old.windows[i].frozen
  elif w.path.usablePath and w.traces.len > 0:
    result = FrozenPick(path: w.path, record: w.record, processing: w.processing)
    when W is SpectrumWindow:
      result.chosen = w.chosen
      if w.visibleMs.lo.finite and w.visibleMs.hi.finite and w.visibleMs.hi > w.visibleMs.lo:
        result.time = w.visibleMs
        if w.axisT0Ms.finite: result.axisT0 = some(w.axisT0Ms)
    let base = w.traces[0] - w.first
    for id in w.traces:
      let index = id - base
      if result.runs.len > 0:
        if index - 1 == result.runs[^1].b:
          result.runs[^1].b = index
        else:
          result.runs.add(index..index)
      else:
        result.runs.add(index..index)
      if result.runs.len > MaxTraceRuns:
        return FrozenPick()
  when W is AnalysisWindow:
    if result.hasFile and w.view == avFk:
      result.fkFrom = if w.params.fkFromMs.finite: some(w.params.fkFromMs) else: none(float64)
      result.fkTo = if w.params.fkToMs.finite: some(w.params.fkToMs) else: none(float64)

func writtenBytes(window: KeptWindow): int =
  var w = initNifWriter(breakDepth = -1)
  let mark = w.text.len
  w.writeWindow(window)
  w.text.len - mark

template forPlotWindows*(spectra, plots, index, window, body: untyped) =
  ## Applies `body` to both window lists, skipping the live Spectrum panel.
  for index in 1..<spectra.len:
    template window: untyped = spectra[index]
    body
  for index in 0..<plots.len:
    template window: untyped = plots[index]
    body

func description(w: SpectrumWindow): KeptWindow =
  KeptWindow(id: w.id, kind: kpFft, display: w.display)

func shownSet(w: AnalysisWindow): Option[AccelSet] =
  if w.view == avVibrator and (w.forces == foSignature or w.params.accelSet == asA):
    result = some(w.params.accelSet)

func description(w: AnalysisWindow): KeptWindow =
  var params = w.params.optionsOf(w.view).applied(w.view, AnalysisParams())
  if w.view == avVibrator: params.copyVibratorForce(w.params)
  result = KeptWindow(id: w.id, kind: kpAnalysis, view: w.view, params: params,
    fileReference: w.view in {avCorrelation, avEnvelope} and w.params.fileReference,
    accelSet: w.shownSet, forces: w.forces)

proc kept(spectra: seq[SpectrumWindow]; plots: seq[AnalysisWindow];
    compare: Option[CompareOptions]; state: PlotBookState; log: var MessageLog): PlotBook =
  # Reserve space for every window's settings before adding frozen traces.
  result = PlotBook(compare: compare)
  var used = "(plots)".len
  if compare.isSome:
    var w = initNifWriter(breakDepth = -1)
    let mark = w.text.len
    w.writeCompare(compare.get)
    used += w.text.len - mark
  forPlotWindows(spectra, plots, i, w):
    let window = w.description
    used += window.writtenBytes
    result.windows.add window
  if used > PlotsBytes:
    for window in result.windows.mitems:
      if window.params.tops.len > 0:
        let had = window.writtenBytes
        window.params.tops = @[]
        used -= had - window.writtenBytes
        if used <= PlotsBytes: break
    log.add(sevWarning, "plots", "The plot settings exceed 256 KiB. Some reference top " &
      "frequencies will come from the project or file when the project opens again.")
  var at = 0
  forPlotWindows(spectra, plots, i, w):
    if w.frozen:
      var window = result.windows[at]
      window.frozen = keptFrozen(w, state.book)
      if window.frozen.hasFile:
        let extra = window.writtenBytes - result.windows[at].writtenBytes
        if used + extra <= PlotsBytes:
          used += extra
          result.windows[at] = window
    inc at

func book*(state: PlotBookState): lent PlotBook {.inline.} =
  ## The most recently derived book.
  state.book

proc skipStartupPlots*(state: var PlotBookState; skip: bool) =
  ## Whether the startup project drops its saved plot windows.
  state.skipAtStart = skip

proc restore*(state: var PlotBookState; book: sink PlotBook; startup: bool):
    tuple[spectra: seq[SpectrumWindow]; plots: seq[AnalysisWindow];
      compare: Option[CompareOptions]] =
  ## Makes the project's empty windows in their saved order, skipping the live Spectrum panel.
  ## `compare`: the options the compare window opens with; `none`: it was not open.
  let skip = startup and state.skipAtStart
  state = PlotBookState(book: book)
  if not skip:
    result.compare = state.book.compare
    for window in state.book.windows:
      let f = window.frozen
      let frozen = f.hasFile
      let file = if frozen: f.path.extractFilename else: ""
      let first = if frozen: f.runs[0].a else: 0
      let restore = if frozen: srWaiting else: srNone
      var count = 0
      for run in f.runs: count += run.b - run.a + 1
      case window.kind
      of kpFft:
        let problem = if frozen: file & " is not open." else: "the plot shows no file"
        result.spectra.add SpectrumWindow(id: window.id, panel: MainPanel,
          display: window.display, frozen: frozen, restore: restore, path: f.path, file: file,
          record: f.record, first: first, chosen: f.chosen, chosenCount: count, visibleMs: f.time,
          axisT0Ms: f.axisT0.get(NaN), processing: f.processing,
          spectrum: Spectrum(problem: problem))
        result.spectra[^1].spectrum.pick = result.spectra[^1].pickOf
      of kpAnalysis:
        let problem = if frozen: file & " is not open." else: awaitingWords(window.view)
        var params = window.params
        if window.view == avFk:
          params.fkFromMs = f.fkFrom.get(NaN)
          params.fkToMs = f.fkTo.get(NaN)
        params.fileReference = window.fileReference
        params.accelSet = window.accelSet.get(asB)
        result.plots.add AnalysisWindow(id: window.id, panel: MainPanel, view: window.view,
          params: params, forces: window.forces, frozen: frozen, restore: restore, path: f.path,
          file: file, record: f.record, first: first, chosenCount: count, processing: f.processing,
          result: AnalysisResult(view: window.view, problem: problem, awaiting: not frozen))
        result.plots[^1].result.pick = result.plots[^1].pickOf

func resolveTraces*(book: PlotBook; kind: KeptPlotKind; id, traceCount: int): seq[int] =
  ## The kept file indices in window order, or empty if a run exceeds the file's bounds.
  let i = book.entry(kind, id)
  if i >= 0:
    for run in book.windows[i].frozen.runs:
      if run.b >= traceCount: return @[]
      for t in run: result.add t

func keepsLivePick[W: SpectrumWindow | AnalysisWindow](w: W): bool {.inline.} =
  w.frozen and w.restore == srNone

func stamp[W: SpectrumWindow | AnalysisWindow](w: W): WindowStamp =
  result = WindowStamp(id: w.id, kind: w.kindOf, frozen: w.frozen)
  when W is SpectrumWindow:
    result.revision = w.freezeApplies
    result.display = w.display
  else:
    result.revision = w.optionsRevision
    result.view = w.view
    result.params = w.params
    result.forces = w.forces
  if w.keepsLivePick:
    # Keep an exact snapshot. Reopen can edit the window's trace ids in place.
    result.held = FrozenStamp(active: true, path: w.path, record: w.record,
      first: w.first, processing: w.processing, traces: w.traces)
    when W is SpectrumWindow:
      result.held.chosen = w.chosen
      result.held.time = w.visibleMs
      result.held.axisT0 = w.axisT0Ms

func matches[W: SpectrumWindow | AnalysisWindow](stamp: WindowStamp; w: W): bool =
  result = stamp.id == w.id and stamp.kind == w.kindOf and stamp.frozen == w.frozen
  when W is SpectrumWindow:
    result = result and stamp.revision == w.freezeApplies and stamp.display == w.display
  else:
    result = result and stamp.revision == w.optionsRevision and stamp.view == w.view and
      stamp.params == w.params and stamp.forces == w.forces
  template held: untyped = stamp.held
  result = result and held.active == w.keepsLivePick
  if result and held.active:
    result = held.path == w.path and held.record == w.record and held.first == w.first and
      held.processing == w.processing and held.traces == w.traces
    when W is SpectrumWindow:
      func sameTime(a, b: float64): bool {.inline.} = a == b or (a.isNaN and b.isNaN)
      result = result and held.chosen == w.chosen and
        sameTime(held.time.lo, w.visibleMs.lo) and sameTime(held.time.hi, w.visibleMs.hi) and
        sameTime(held.axisT0, w.axisT0Ms)

proc update*(state: var PlotBookState; spectra: seq[SpectrumWindow]; plots: seq[AnalysisWindow];
    compare: Option[CompareOptions]; log: var MessageLog): bool =
  ## Derives the book when the windows, their settings or their frozen picks change.
  ## `compare` holds the compare window's options while it is open.
  let count = max(spectra.len - 1, 0) + plots.len
  var changed = state.stamps.len != count or state.book.windows.len != count or
    not same(compare, state.book.compare)
  if not changed:
    var at = 0
    block checking:
      forPlotWindows(spectra, plots, i, w):
        if not state.stamps[at].matches(w):
          changed = true
          break checking
        inc at
  if changed:
    let book = kept(spectra, plots, compare, state, log)
    state.stamps.setLen count
    var said: typeof(state.said)
    var at = 0
    forPlotWindows(spectra, plots, i, w):
      let kind = book.windows[at].kind
      if not state.stamps[at].matches(w):
        state.stamps[at] = w.stamp
      if w.frozen:
        if w.id in state.said[kind]:
          said[kind].incl w.id
        elif not book.windows[at].frozen.hasFile:
          log.add(sevWarning, PlotSources[ord(kind)], w.title &
            " cannot be kept frozen. It will follow the plot when the project opens again.")
          said[kind].incl w.id
      inc at
    state.said = said
    result = book != state.book
    if result: state.book = book
