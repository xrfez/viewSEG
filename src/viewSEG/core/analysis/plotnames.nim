## The names of an analysis window: `AnalysisWindow` (an analysis window of a plot, with
## what it asked and what it answered), how a view, a window and its traces are
## said in words, and the smallest free window id. The words are of the answer on show
## (`AnalysisResult.pick`), never of the traces an answer is awaited for.
## `core/analysis` re-exports every name here.

import ../[edits, geophonefix, panels, plotcursor, processing, sigtypes]
from ../editmarks import shiftNote
from ../spectra import SpectrumRestore, srNone
import plotmodel

type
  AnalysisWindow* = object
    ## An analysis window (New plot): a view of traces of a plot's file,
    ## opened on the plot's selection or the trace under the pointer. Not
    ## frozen, it follows that plot: the selection, or what the view shows
    ## of the record with none, and the record, the sort, the kills and the
    ## filters. Frozen, it keeps the traces and the file it had.
    ## Its file, traces, sweep, settings and what was done to the traces are what it asked
    ## for last (`pickOf`). What the picture on show is of comes back with the answer
    ## (`result.pick`), and the words read that alone.
    id*: int ## from 1, as `state`'s `plots` lists them
    view*: AnalysisView
    params*: AnalysisParams
    frozen*: bool ## keeps the traces and the file it had when frozen
    panel*: PanelId ## the plot it is of
    file*: string ## its file's name
    path*: string ## the source file for a saved pick
    restore*: SpectrumRestore ## a restored frozen pick's status until it attaches
    chosenCount*: int ## the saved pick's trace count while its file is absent
    forces*: ForceOwner ## whose 100 % force and drive `params` holds
    sweep*: SweepIdentity ## a signature file's sweep: when, which controller, vibrator and point
    record*: string ## the record's FFID, or its place in the file
    traces*: seq[int] ## survey-wide ids, in the order drawn
    first*: int ## the first one's index in its file
    archiveSeen*: string ## the chosen reference it was asked with; "" for none
    archiveRev*: int = -1 ## the archive's revision then
    fileRef*: bool
      ## one of its record's first 64 traces has the vibrator reference code (21), found
      ## when the window asked (a correlation's, an envelope's): the button is offered
    pilotKey*: string
      ## a correlation against a pilot of the record: its trace and what changes it
      ## (reversal, a kill, its own filter) when it was asked; "" for none
    processing*: Processing ## the plot's filters when it asked last
    filters*: string ## them in words; "" for none
    killed*: seq[int] ## its traces killed when it asked last (indices in the file)
    editsSeen*: int ## its file's edits' revision then
    ownKey*: string ## the own filters of its traces when it asked last
    own*: seq[FilterEntry] ## those filters, kept while the window is frozen
    shifts*: seq[ShiftEntry] ## time shifts, kept while the window is frozen
    reversed*: seq[int]
      ## file indices effectively reversed when it asked last, ascending, kept
      ## while frozen
    allReversed*: bool
      ## reverse-all was on when it asked last, kept while frozen
    goneNote*: string
      ## set when the window's reference was deleted: one sentence, the name; "" once an
      ## answer asked for after the deletion is taken
    goneGen*: uint64
      ## The newest Vibrator signature request's gen when deletion set `goneNote`.
      ## Cross-correlation rejects older answers through `since`.
    result*: AnalysisResult ## the newest answer taken in
    asked*: uint64 ## the newest request's gen
    since*: uint64 ## answers to requests from before this are not its
    waiting*: bool ## an answer newer than `result` is on its way
    asks*: int ## requests made (for tests)
    cursor*: PlotCursor
      ## where the keys hold its cursor: an image's column and row, a curve
      ## plot's point and curve
    cursorOn*: int ## the plot it is held in (curve views: 0 the top one)
    front*: int ## bumped when it is to be brought forward
    revision*: int ## bumped on every change
    optionsRevision*: int ## bumped when a display command can change the kept description
    pickSession*: int = -1 ## the plot's file when the traces were last chosen
    pickGather*: int = -1 ## and the record
    pickSelected*: int = -1 ## the selection's revision then
    pickLast*: int = -1 ## and that of the traces selected last (`LastTraces`)
    missingSelection*: string
      ## which of the traces selected last the record followed lacks; "" for none, or
      ## when the record has a selection of its own. Said with the answer asked for with
      ## it (`PlotPick.missingSelection`)
    pickOrder*: uint64 ## the plot's sort generation then
    pickSource*: uint64 ## the record's generation then
    pickShown*: int = -1 ## how many traces the plot had laid out then
    pickEdits*: int = -1
      ## the stamp of the file's edits and the trace rules then, when the plot's own
      ## choice was taken; -1 when the traces were selected or named

const MaxAnalysisWindows* = 32 ## analysis windows open at once, at most
const MaxPlotTraces* = 256
  ## The most traces taken by an analysis pick before view-specific limits.

func reference*(w: AnalysisWindow): lent string {.inline.} =
  ## The reference of the displayed answer, unchanged while a newer one is on its way.
  w.result.reference

func viewName*(v: AnalysisView): string =
  ## A view's name as the menus say it: "Spectrogram".
  case v
  of avSpectrogram: "Spectrogram"
  of avEnvelope: "Envelope and instantaneous frequency"
  of avCorrelation: "Cross-correlation"
  of avVibrator: "Vibrator signature"
  of avFk: "f-k"
  of avOrientation: "Node orientation"

func awaitingWords*(v: AnalysisView): string =
  ## What an analysis window of view `v` says while it has no trace to show:
  ## what to click in the Seismic window.
  case v
  of avSpectrogram: "Click a trace in the Seismic window to show its spectrogram."
  of avEnvelope:
    "Click a trace in the Seismic window to show its envelope and instantaneous frequency."
  of avCorrelation:
    "Click a trace in the Seismic window to correlate it with the chosen reference."
  of avVibrator:
    "Click a trace of a vibrator record in the Seismic window to show its reference, " &
      "ground force, mass and baseplate."
  of avFk:
    "Select at least " & $MinFkTraces & " traces in the Seismic window to show their f-k."
  of avOrientation: "Open a record with traces to show the node's orientation."

func pickOf*(w: AnalysisWindow): PlotPick =
  ## What `w` asks for now, as its request carries it (`backTo` is the way back).
  PlotPick(file: w.file, path: w.path, record: w.record,
    missingSelection: w.missingSelection, filters: w.filters, traces: w.traces,
    first: w.first, sweep: w.sweep, forces: w.forces, params: w.params,
    processing: w.processing, own: w.own, shifts: w.shifts, reversed: w.reversed,
    allReversed: w.allReversed)

proc backTo*(w: var AnalysisWindow; pick: PlotPick) =
  ## `w` asks for `pick` again and nothing else: every field `pickOf` reads.
  w.file = pick.file
  w.path = pick.path
  w.record = pick.record
  w.missingSelection = pick.missingSelection
  w.filters = pick.filters
  w.traces = pick.traces
  w.first = pick.first
  w.sweep = pick.sweep
  w.forces = pick.forces
  w.params = pick.params
  w.processing = pick.processing
  w.own = pick.own
  w.shifts = pick.shifts
  w.reversed = pick.reversed
  w.allReversed = pick.allReversed

func ownLine*(w: AnalysisWindow): string =
  ## What the window says of its traces' own filters, in the place it names
  ## them: "Trace 12: own filter, band-pass 10-60 Hz", or how many. "" for none.
  template pick: untyped = w.result.pick
  if pick.traces.len == 0: return ""
  let base = pick.traces[0] - pick.first
  var own = newSeq[OwnFilter](pick.traces.len)
  for i, t in pick.traces:
    let at = entryAt(pick.own, t - base)
    if at >= 0: own[i] = pick.own[at].filter
  ownShownWords(pick.first, own)

func shiftLine*(w: AnalysisWindow): string =
  ## What the window says of its traces' time shifts, in the place it names
  ## an own filter: "Trace 12: shifted +8 ms", or how many. "" for none.
  template pick: untyped = w.result.pick
  if pick.traces.len == 0: return ""
  let base = pick.traces[0] - pick.first
  var ms = newSeq[float64](pick.traces.len)
  for i, t in pick.traces:
    ms[i] = shiftAt(pick.shifts, t - base)
  shiftNote(pick.first, ms)

func reverseLine*(w: AnalysisWindow): string =
  ## What the window says of its traces' reversal, in the place it names an
  ## own filter: "Trace 12: reversed", or how many; "All traces are reversed"
  ## when reverse-all is on and every trace it shows is. "" for none.
  template pick: untyped = w.result.pick
  if pick.traces.len == 0: return ""
  let base = pick.traces[0] - pick.first
  var on = newSeq[bool](pick.traces.len)
  for i, t in pick.traces:
    let fileTrace = t - base
    for r in pick.reversed:
      if r == fileTrace: on[i] = true
  reverseShownWords(pick.first, on, pick.allReversed)

func label*(w: AnalysisWindow): string =
  ## What the picture on show is of, in words: "trace 12 · FFID 151 · shot.sgd". Never
  ## the traces an answer is awaited for.
  template pick: untyped = w.result.pick
  let count = if w.restore == srNone: pick.traces.len else: w.chosenCount
  if count == 0:
    result = if pick.file.len > 0: "nothing · " & pick.file else: "nothing"
  else:
    result = if count == 1: "trace " & $(pick.first + 1) else: $count & " traces"
    if pick.record.len > 0: result.add " · " & pick.record
    if pick.file.len > 0: result.add " · " & pick.file

func headLine*(w: AnalysisWindow): string =
  ## The line `w` draws above its warning and its note: which of the traces selected last
  ## its record lacks ("station 1 112 is not in this record: "), what it is of, then, " · "
  ## between, what was done to its traces and which were left out. A trace's own filter
  ## (said not to be applied against a reference), reversals, time shifts, the plot's
  ## filters with the traces they passed by, that the low end the plot restores is not
  ## restored here (a window against a reference, which reads the traces as recorded, does
  ## not say it), the traces not read, left out, taken as
  ## zeros or at another interval, and that the answer is awaited. The note repeats none
  ## of these. All of it is of the answer on show; of one awaited the line says
  ## "working it out..." and nothing else.
  let r = w.result
  result = if w.frozen: "Frozen · " & w.label else: w.label
  if r.pick.missingSelection.len > 0: result = r.pick.missingSelection & ": " & result
  # against a reference (one actually used) nothing is filtered: the filters' words are not
  # shown, and a trace's own filter is said not to be applied (Explain says so too)
  let rawWindow = w.view in {avCorrelation, avVibrator} or
    (w.view == avEnvelope and r.plots.len > 1 and r.plots[1].title == "Phase against the reference")
  let own = w.ownLine
  if own.len > 0: result.add " · " & own & (if rawWindow: " (not applied here)" else: "")
  let rev = w.reverseLine
  if rev.len > 0: result.add " · " & rev
  let shifted = w.shiftLine
  if shifted.len > 0: result.add " · " & shifted
  if r.pick.filters.len > 0 and not rawWindow:
    result.add " · filters: " & r.pick.filters
    if r.passedBy > 0: result.add " (" & passedWords(r.passedBy) & ")"
  if r.pick.processing.geophone.on and not rawWindow: result.add " · " & LowEndNotHere
  if r.notDrawn > 0:
    result.add " · " & $r.notDrawn & " more traces not read (the window draws " &
      $MaxAnalysisCurves & ")"
  if r.leftOut > 0:
    result.add " · " & $r.leftOut & " left out (killed, dead or unreadable" &
      (if r.notNumber > 0: "; " & $r.notNumber & " with a sample that is not a number" else: "") &
      ")"
  if r.zeroed > 0:
    result.add " · " & $r.zeroed & " with a sample that is not a number, taken as zeros"
  if r.atOtherInterval > 0: result.add " · " & $r.atOtherInterval & " at another interval"
  if w.waiting: result.add " · working it out..."

func title*(w: AnalysisWindow): string =
  ## A window's title: "Spectrogram 2: trace 12 · FFID 151 · shot.sgd".
  let clock = w.result.pick.sweep.clockOf
  w.view.viewName & " " & $w.id & ": " & w.label & (if clock.len > 0: " · " & clock else: "")

func identityCopy*(w: AnalysisWindow): string =
  ## What a click on a signature window's identity line copies, one line of text: the file
  ## name, the sweep's identity (when, controller, vibrator, the point when the file gives it)
  ## and the verdict; "" for any other window.
  template pick: untyped = w.result.pick
  let words = pick.sweep.identityLine
  if words.len == 0: return
  result = (if pick.file.len > 0: pick.file & " · " else: "") & words
  if pick.sweep.limits.card > 0:
    result.add " · controller tripped " & pick.sweep.limits.limitsWords
  if w.result.problem.len == 0 and (w.result.qc.rows.len > 0 or
      w.result.qc.plan.delayFails): result.add " · " & w.result.qc.line

func freePlotId*(windows: openArray[AnalysisWindow]): int =
  ## The smallest id no window has, from 1.
  result = 1
  var taken = true
  while taken:
    taken = false
    for w in windows:
      if w.id == result:
        taken = true
        inc result
