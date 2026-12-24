## The FFT windows' Spectrogram requests and answers. Negative reader IDs give
## them their own queue entries alongside the New plot windows.

import std/tables
import ../[analysis, analysisreader, edits, jobs, session, spectra]

type
  ImageSlot = object
    session: SessionId ## the file the image is read from
    spectrumGen: uint64
    asked: uint64
    params: AnalysisParams
    answer: AnalysisResult

  FftImageState* = object
    ## One Spectrogram request or answer per FFT window, owned by AppState.
    slots: Table[int, ImageSlot]
    serial: uint64

func readerId(id: int): int {.inline.} = -id - 1

proc needsImage*(state: FftImageState; sp: Spectrum; params: AnalysisParams): bool =
  ## Whether the shown spectrum has a trace with no matching image or request.
  if sp.trace.samples.len > 0:
    if sp.id in state.slots:
      template slot: untyped = state.slots[sp.id]
      result = slot.spectrumGen != sp.gen or slot.params != params
    else:
      result = true

proc askImage*(state: var FftImageState; reader: AnalysisReader; jobs: Jobs;
    s: Session; sp: Spectrum; params: AnalysisParams) =
  ## Requests the same Spectrogram as New plot for the spectrum's first trace.
  if jobs.hold(s.path):
    template trace: untyped = sp.trace
    inc state.serial
    state.slots[sp.id] = ImageSlot(session: s.id, spectrumGen: sp.gen,
      asked: state.serial, params: params)
    var a = AnalysisAsk(id: readerId(sp.id), gen: state.serial, view: avSpectrogram, params: params,
      file: s.filePtr, correlated: s.correlatedView, path: s.path, size: s.size,
      traces: @[trace.index], processing: trace.processing, own: trace.own)
    if trace.reversed: a.reversed = @[trace.index]
    if trace.shiftMs != 0: a.shifts = @[ShiftEntry(trace: trace.index, ms: trace.shiftMs)]
    reader.ask move a

proc hideImages*(state: var FftImageState; reader: AnalysisReader; shown: openArray[int]) =
  ## Drops in-flight work when its strip leaves the screen. A finished answer
  ## can be shown again when the user unticks Phase or opens a collapsed window.
  var dropped: seq[int]
  for id, slot in state.slots.pairs:
    if slot.answer.gen == 0 and id notin shown:
      reader.cancel(readerId(id))
      dropped.add id
  for id in dropped: state.slots.del id

proc dropImage*(state: var FftImageState; reader: AnalysisReader; id: int) =
  ## Releases the image and cancels the work of a closed FFT window.
  reader.cancel(readerId(id))
  state.slots.del id

proc dropFile*(state: var FftImageState; reader: AnalysisReader; session: SessionId;
    windows: openArray[SpectrumWindow]) =
  ## Cancels the image work of `windows` that reads a closing file and releases its images.
  ## A frozen window keeps a finished image.
  for w in windows:
    if w.id in state.slots:
      template slot: untyped = state.slots[w.id]
      if slot.session == session and not (w.frozen and slot.answer.gen > 0):
        state.dropImage(reader, w.id)

proc takeImage*(state: var FftImageState; answer: sink AnalysisResult) =
  ## Accepts an answer only for the request still held by its window.
  let id = readerId(answer.id)
  if id in state.slots:
    if answer.gen == state.slots[id].asked:
      state.slots[id].answer = move answer

proc imageFor*(state: FftImageState; sp: Spectrum): lent AnalysisResult =
  ## The Spectrogram answer for this spectrum, or an empty result while it is pending.
  let empty {.global.} = AnalysisResult()
  result = empty
  if sp.id in state.slots:
    if state.slots[sp.id].spectrumGen == sp.gen:
      result = state.slots[sp.id].answer
