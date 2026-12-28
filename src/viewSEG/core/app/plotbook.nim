## Descriptions of the project's plot windows in layout.nif.

import std/[math, options, os]
import ../[log, nif, processing, settingsnif, spectra, viewport]
from ../panels import MainPanel

const
  PlotsBytes = 256 * 1024
  MaxTraceRuns = 256
  ChosenNames: array[SpectrumOf, string] = ["nothing", "trace", "selection", "visible"]

type
  FrozenFft = object
    path, record: string
    runs: seq[Slice[int]]
    time: Span
    axisT0: Option[float64]
    chosen: SpectrumOf
    processing: Processing

  KeptFft = object
    id: int
    display: SpectrumDisplay
    frozen: FrozenFft

  PlotBook* = object
    ## The descriptions in a project's (plots) node.
    ffts: seq[KeptFft]

  FftStamp = object
    # A frozen pick keeps its file indices even if reopening gives it new session IDs.
    id, freezes: int
    display: SpectrumDisplay
    frozen: bool

  PlotBookState* = object
    ## The last derived book and the window settings it was derived from.
    book: PlotBook
    stamps: seq[FftStamp]
    said: set[1..MaxSpectrumWindows + 1]
    skipAtStart: bool

func len*(book: PlotBook): int {.inline.} =
  ## The number of FFT descriptions in the book.
  book.ffts.len

func `==`*(a, b: PlotBook): bool =
  ## Whether both books describe the same windows in the same order.
  a.ffts == b.ffts

func hasFile(f: FrozenFft): bool {.inline.} = f.runs.len > 0

func usablePath(path: string): bool =
  path.isAbsolute and '\0' notin path

func finite(x: float64): bool {.inline.} = abs(x) < Inf

proc writeFft(w: var NifWriter; fft: KeptFft) =
  w.open("fft")
  w.add int64(fft.id)
  w.spectrumDisplay("display", fft.display)
  let f = fft.frozen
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
    w.writeProcessing(f.processing, "filters")
    w.close()
  w.close()

proc writePlots*(w: var NifWriter; book: PlotBook) =
  ## Writes a (plots) node when the book has windows.
  if book.len > 0:
    w.open("plots")
    for fft in book.ffts: w.writeFft(fft)
    w.close()

proc say(problems: var seq[string]; name: string; n: NifNode; text: string) =
  if problems.len < WordedProblems: problems.add name & " line " & $n.line & ": " & text
  else: problems.add ""

func readChosen(n: NifNode): SpectrumOf =
  if n.kids.len == 1:
    if n.kids[0].kind == nkIdent:
      for choice, name in ChosenNames:
        if n.kids[0].text == name: return choice

func atomText(n: NifNode): string =
  if n.kids.len == 1:
    if n.kids[0].kind == nkString: result = n.kids[0].text

func number(n: NifNode): float64 =
  case n.kind
  of nkInt: float64(n.intVal)
  of nkFloat: n.floatVal
  else: NaN

func readRuns(n: NifNode): seq[Slice[int]] =
  if n.kids.len in 2..MaxTraceRuns * 2 and n.kids.len mod 2 == 0:
    var count = 0
    var last = -1'i64
    for i in countup(0, n.kids.high, 2):
      let a = n.kids[i]
      let b = n.kids[i + 1]
      if a.kind == nkInt and b.kind == nkInt:
        if a.intVal >= 0 and b.intVal >= a.intVal and b.intVal < int64(high(int)):
          if a.intVal > last and b.intVal - a.intVal < MaxSpectrumTraces - count:
            result.add(int(a.intVal)..int(b.intVal))
            count += int(b.intVal - a.intVal) + 1
            last = b.intVal
          else:
            return @[]
        else:
          return @[]
      else:
        return @[]

proc readFrozen(n: NifNode; name: string; problems: var seq[string]): FrozenFft =
  result = FrozenFft()
  for c in n.kids:
    if c.kind == nkTree:
      case c.tag
      of "file": result.path = c.atomText
      of "record": result.record = c.atomText
      of "chosen": result.chosen = readChosen(c)
      of "traces": result.runs = readRuns(c)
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
      of "filters": result.processing = readProcessing(c, name, Processing(), problems)
      else: problems.say(name, c, "Unknown frozen FFT setting; skipped.")
    else:
      problems.say(name, c, "Unknown frozen FFT setting; skipped.")
  if not result.path.usablePath or not result.hasFile:
    result = FrozenFft()
    problems.say(name, n, "Invalid frozen FFT file or trace runs; the window follows the plot.")

proc readPlots*(n: NifNode; name: string; problems: var seq[string]): PlotBook {.raises: [].} =
  ## Reads up to 32 FFT descriptions from a parsed (plots) node of up to 256 KiB.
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
    var ids: set[1..MaxSpectrumWindows + 1]
    for c in n.kids:
      if not c.isTree("fft"):
        problems.say(name, c, "Unknown kind of plot window; skipped.")
      elif c.kids.len == 0:
        problems.say(name, c, "An FFT window needs an id; skipped.")
      else:
        let id = c.kids[0]
        if id.kind != nkInt:
          problems.say(name, c, "An FFT window needs a whole-number id; skipped.")
        elif id.intVal notin 1..MaxSpectrumWindows + 1:
          problems.say(name, c, "FFT window id " & $id.intVal & " is out of range; skipped.")
        elif int(id.intVal) in ids:
          problems.say(name, c, "FFT window id " & $id.intVal & " is repeated; skipped.")
        elif result.len == MaxSpectrumWindows:
          problems.say(name, c, "More than " & $MaxSpectrumWindows & " FFT windows; skipped.")
        else:
          let number = int(id.intVal)
          ids.incl number
          var fft = KeptFft(id: number, display: SpectrumDisplay())
          for i in 1..<c.kids.len:
            let setting = c.kids[i]
            if setting.isTree("display"):
              fft.display = readSpectrumDisplay(setting, name, problems)
            elif setting.isTree("frozen"):
              fft.frozen = readFrozen(setting, name, problems)
            else:
              problems.say(name, setting, "Unknown FFT window setting; skipped.")
          result.ffts.add fft

func entry(book: PlotBook; id: int): int =
  for i, fft in book.ffts:
    if fft.id == id: return i
  result = -1

func keptFrozen(w: SpectrumWindow; old: PlotBook): FrozenFft =
  if w.restore != srNone:
    let i = old.entry(w.id)
    if i >= 0: result = old.ffts[i].frozen
  elif w.path.usablePath and w.traces.len > 0:
    result = FrozenFft(path: w.path, record: w.record, chosen: w.chosen, processing: w.processing)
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
        return FrozenFft()

func writtenBytes(fft: KeptFft): int =
  var w = initNifWriter(breakDepth = -1)
  let mark = w.text.len
  w.writeFft(fft)
  w.text.len - mark

func kept(spectra: seq[SpectrumWindow]; old: PlotBook): PlotBook =
  # Reserve space for every window's settings before adding frozen traces.
  var used = "(plots)".len
  for i in 1..<spectra.len:
    let w = KeptFft(id: spectra[i].id, display: spectra[i].display)
    used += w.writtenBytes
    result.ffts.add w
  for i in 1..<spectra.len:
    if spectra[i].frozen:
      var fft = result.ffts[i - 1]
      fft.frozen = keptFrozen(spectra[i], old)
      if fft.frozen.hasFile:
        let extra = fft.writtenBytes - result.ffts[i - 1].writtenBytes
        if used + extra <= PlotsBytes:
          used += extra
          result.ffts[i - 1] = fft

func book*(state: PlotBookState): lent PlotBook {.inline.} =
  ## The most recently derived book.
  state.book

proc skipStartupPlots*(state: var PlotBookState; skip: bool) =
  ## Whether the startup project's saved FFT windows are suppressed.
  state.skipAtStart = skip

proc restore*(state: var PlotBookState; book: sink PlotBook; startup: bool):
    seq[SpectrumWindow] =
  ## Takes a project's book and makes its empty FFT windows in their saved order.
  let skip = startup and state.skipAtStart
  state = PlotBookState(book: book)
  if not skip:
    for fft in state.book.ffts:
      var w = SpectrumWindow(id: fft.id, display: fft.display, panel: MainPanel,
        spectrum: Spectrum(problem: "the plot shows no file"))
      let f = fft.frozen
      if f.hasFile:
        w.frozen = true
        w.restore = srWaiting
        w.path = f.path
        w.file = f.path.extractFilename
        w.record = f.record
        w.first = f.runs[0].a
        for run in f.runs: w.chosenCount += run.b - run.a + 1
        w.chosen = f.chosen
        w.visibleMs = f.time
        w.axisT0Ms = f.axisT0.get(NaN)
        w.processing = f.processing
        w.spectrum.problem = w.file & " is not open."
      result.add w

func resolveTraces*(book: PlotBook; id, traceCount: int): seq[int] =
  ## The kept file indices in order, or an empty list if a run exceeds the file's bounds.
  let i = book.entry(id)
  if i >= 0:
    for run in book.ffts[i].frozen.runs:
      if run.b >= traceCount: return @[]
      for t in run: result.add t

proc update*(state: var PlotBookState; spectra: seq[SpectrumWindow]; log: var MessageLog): bool =
  ## Derives and compares the book after a change to the FFT list, display or freeze state.
  var changed = state.stamps.len != spectra.len - 1 or state.book.len != spectra.len - 1
  if not changed:
    for i in 1..<spectra.len:
      template w: untyped = spectra[i]
      if state.stamps[i - 1] != FftStamp(id: w.id, display: w.display,
          frozen: w.frozen, freezes: w.freezeApplies):
        changed = true
        break
  if changed:
    let book = kept(spectra, state.book)
    state.stamps.setLen 0
    var said: typeof(state.said)
    for i in 1..<spectra.len:
      template w: untyped = spectra[i]
      state.stamps.add FftStamp(id: w.id, display: w.display,
        frozen: w.frozen, freezes: w.freezeApplies)
      if w.frozen and w.id in state.said:
        said.incl w.id
      elif w.frozen and not book.ffts[i - 1].frozen.hasFile:
        log.add(sevWarning, "spectrum", w.title &
          " cannot be kept frozen. It will follow the plot when the project opens again.")
        said.incl w.id
    state.said = said
    result = book != state.book
    if result: state.book = book
