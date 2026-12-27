## The Spectrum window's control words and the named `spectrumOptions` read. One table gives
## each control's label and tooltip to the window (the live panel and the FFT windows share
## the table; phase is the live panel's) and to the agent, with the value, availability and
## the command that sets it. A window's rows carry its ID: "spectrum.0.db" is the live
## panel's dB button,
## "spectrum.2.db" the second FFT window's. The words that depend on the window (what the
## plot's filters do, the time a frozen window is on) are made here from the window itself.

import command, optiondocs, phasepicture, spectra, state, valuetext

type
  SpectrumOption* = enum ## A control of a spectrum window, in draw order.
    soDb
    soLinear
    soLog
    soRaw
    soProcessed
    soResponse
    soPhase
    soPhasePicture
    soTime
    soReset
    soFreeze
    soAux

const
  FreezeLabel* = "Freeze" ## The text beside the pin.
  FreezeSentence* = "keep these traces while the plot moves on"
    ## The sentence after the label in the Freeze tooltip.
  FreezeTip* = FreezeLabel & ": " & FreezeSentence
    ## The tooltip of the Freeze pin in the spectrum and analysis windows.
  NoFilterOn = "No filter is on in the plot"
  ChangeLevel = ". Requires change."
  DisplayChange = "command \"" & $ckSpectrumDisplay & "\": spectrum (the window's id: "
  NoReset = "No command resets the options: `spectrum display` sets each one in " &
    "`spectrumShow`"

  Words: array[SpectrumOption, OptionDoc] = [
    soDb: OptionDoc(id: "db", label: "dB", explain: "Amplitude in dB, 0 dB at the largest " &
      "of the curves (raw and processed on one scale); a sine between two bins reads up to " &
      "about 3 dB low"),
    soLinear: OptionDoc(id: "linear", label: "Linear", explain: "Amplitude in the file's " &
      "sample units: a sine of amplitude A on a bin reads A; between two bins it reads up " &
      "to about 3 dB (a factor of 0.71) low"),
    soLog: OptionDoc(id: "log", label: "Log frequency",
      explain: "The frequency axis logarithmic (0 Hz left out)"),
    soRaw: OptionDoc(id: "raw", label: "Raw",
      explain: "The trace with its own filter, before the plot's filters"),
    soProcessed: OptionDoc(id: "processed", label: "Processed"),
    soResponse: OptionDoc(id: "response", label: "Response"),
    soPhase: OptionDoc(id: "phase", label: "Phase"),
    soPhasePicture: OptionDoc(id: "phase.picture", label: "Phase picture"),
    soTime: OptionDoc(id: "time", label: "Visible time"),
    soReset: OptionDoc(id: "reset"),
    soFreeze: OptionDoc(id: "freeze", label: FreezeLabel, explain: FreezeTip),
    soAux: OptionDoc(id: "filter-aux", label: "Filter the Aux traces too", explain: "Ticks " &
      "\"Filter the Aux traces too\" in the Seismic window's Filters, so its auxiliary " &
      "traces go through the filters in the plot and in the spectra (untick it there to " &
      "undo)")]

func processedReady(w: SpectrumWindow): bool =
  # Whether Processed can be ticked: a processed curve is there, or the
  # plot's filters change the samples and the answer in hand has not
  # already said they produced none. A trace's own filter is part of the
  # raw curve, not processing, so it does not unlock the box.
  if w.spectrum.processed.len > 0: return true
  if not w.processing.hasFilters: return false
  if w.spectrum.raw.len > 0 and not w.waiting: return false
  true

func processedTip(w: SpectrumWindow): string =
  # The Processed box's tooltip: what the curve went through, or why there is none.
  if w.processedReady and w.spectrum.filters.len > 0:
    "Through the plot's filters: " & w.spectrum.filters
  elif not w.processing.hasFilters: NoFilterOn
  elif w.spectrum.filters.len > 0: "No processed curve: " & w.filterText
  else: NoFilterOn

func responseTip*(w: SpectrumWindow): string =
  ## The Response box's tooltip: the plot's filters' response. A trace's own
  ## filter is named in the window's line of words, not drawn as this curve.
  if w.spectrum.hasResponse:
    "Under the curves, the gain the plot's filters apply at each frequency (an impulse " &
      "put through them, as the traces are), 0 dB at the top of the curves: what they do, " &
      "where the processed curve shows what the data and the window make of it"
  elif not w.processing.hasFilters: NoFilterOn
  elif w.spectrum.response.len > 0:
    "The filters reached none of these traces: their response is not drawn"
  else: "The plot has no pass band or notch to draw"

func phaseTip(w: SpectrumWindow): string =
  # The Phase box's tooltip.
  if w.hasPhase:
    "The phase of this trace, under its amplitude. " & PhaseHelp
  else: "The phase is drawn for the spectrum of one trace"

func timeTip(w: SpectrumWindow): string =
  # The Visible time box's tooltip; a frozen FFT window names the time it is frozen on.
  if w.id == LiveSpectrum or not w.frozen:
    "The time the Seismic window shows; off: the whole trace"
  else:
    "The time this window is frozen on (" & valueText(w.visibleMs.lo) & " to " &
      valueText(w.visibleMs.hi) & " ms); off: the whole trace"

func onOff(on: bool): string = (if on: "on" else: "off")

func spectrumRow*(w: SpectrumWindow; o: SpectrumOption): OptionDoc =
  ## The row of control `o` of window `w`: the table's words, or the ones that depend on the
  ## window, and the value, availability and command of the window now. The value is the
  ## box as drawn: a locked box reads "off" whatever the window has stored.
  let d = w.display
  let show = DisplayChange & $w.id & "), spectrumShow ("
  result = Words[o]
  result.id = "spectrum." & $w.id & "." & result.id
  result.available = true
  var change = ""
  case o
  of soDb:
    result.value = onOff(d.scale == ssDb)
    change = "scale: \"dB\")"
  of soLinear:
    result.value = onOff(d.scale == ssLinear)
    change = "scale: \"linear\")"
  of soLog:
    result.value = onOff(d.logFrequency)
    change = "logFrequency: true or false)"
  of soRaw:
    result.value = onOff(d.raw)
    change = "raw: true or false)"
  of soProcessed:
    result.explain = w.processedTip
    result.available = w.processedReady
    result.value = onOff(d.processed and result.available)
    change = "processed: true or false)"
  of soResponse:
    result.explain = w.responseTip
    result.available = w.spectrum.hasResponse
    result.value = onOff(d.response and result.available)
    change = "response: true or false)"
  of soPhase:
    result.explain = w.phaseTip
    result.available = w.hasPhase
    result.value = onOff(d.phase and result.available)
    change = "phase: true or false)"
  of soPhasePicture:
    result.explain = phasePictureTip(d.phasePicture)
    result.value = $d.phasePicture
    change = "phasePicture: \"" & $ppUnwrapped & "\", \"" & $ppMagnitude & "\", \"" &
      $ppSigned & "\" or \"" & $ppDelayRemoved & "\")"
  of soTime:
    result.explain = w.timeTip
    result.value = onOff(d.time == stVisible)
    change = "time: \"visible time\" or \"whole trace\")"
  of soReset:
    result.label = ResetLabel
    result.explain = resetTip("an FFT window", "a new FFT window")
    result.value = ""
    result.refused = NoReset
  of soFreeze:
    result.value = onOff(w.frozen)
    result.change = DisplayChange & $w.id & "), frozen (true or false)" & ChangeLevel
  of soAux:
    result.value = "off"
    result.change = "command \"" & $ckProcessing & "\": panel (" & $w.panel &
      "), processing (the plot's filters as `state` panels gives them, with aux: true)" &
      ChangeLevel
  if result.change.len == 0 and result.refused.len == 0: result.change = show & change &
    ChangeLevel
  if not result.available: result.whyNot = result.explain

func auxOffered*(st: AppState; w: SpectrumWindow): bool =
  ## Whether the window offers its button that ticks the plot's Aux toggle: auxiliary
  ## traces were not filtered, the window follows the plot, and the toggle is not on yet.
  result = false
  if w.auxUnfiltered and not w.frozen:
    let k = st.findPanel(w.panel)
    result = k >= 0 and st.panels[k].layers.len > 0 and not st.panels[k].layers[0].processing.aux

func spectrumRows*(st: AppState; w: SpectrumWindow): seq[OptionDoc] =
  ## The controls window `w` draws, in draw order. Phase and Phase picture are live-panel
  ## controls. Reset is for FFT windows and the Aux button appears while offered.
  for o in SpectrumOption:
    if (o != soReset or w.id != LiveSpectrum) and
        (o notin {soPhase, soPhasePicture} or w.id == LiveSpectrum) and
        (o != soAux or st.auxOffered(w)):
      result.add w.spectrumRow(o)

proc spectrumDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of every spectrum window, the live panel first, then the FFT windows in
  ## the order they are kept.
  for w in st.spectra: result.add st.spectrumRows(w)
