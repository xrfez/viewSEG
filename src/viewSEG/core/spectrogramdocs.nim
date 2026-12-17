## Labels and tooltips for the Spectrogram controls and its named `spectrogramOptions` read.
## Each window has the same rows in draw order, identified by its analysis window ID.

import command, optiondocs, plotdocs, plotoptions, spectrumdocs, state

type
  SpectrogramOption* = enum ## A Spectrogram control, in draw order.
    sgoFrame
    sgoOverlap
    sgoFloor
    sgoMap
    sgoReset
    sgoFreeze

const Words: array[SpectrogramOption, OptionDoc] = [
  sgoFrame: OptionDoc(id: "frame", label: "Frame", unit: "ms",
    explain: "Each frame's length (a Hann window): longer resolves frequency finer and time " &
      "coarser (a frame of W ms resolves about 2/W kHz)"),
  sgoOverlap: OptionDoc(id: "overlap", label: "overlap", unit: "%",
    explain: "How much a frame overlaps the next, % (0 to 95)"),
  sgoFloor: OptionDoc(id: "floor", label: "floor", unit: "dB",
    explain: "The lowest dB drawn: the colour map's low end (0 dB is the largest amplitude)"),
  sgoMap: OptionDoc(id: "map", label: "Colour map", explain: "The colour map, as density's"),
  sgoReset: OptionDoc(id: "reset", label: ResetLabel, explain: ResetTip),
  sgoFreeze: OptionDoc(id: "freeze", label: FreezeLabel, explain: FreezeTip)]

func spectrogramWords*(option: SpectrogramOption): OptionDoc {.inline.} =
  ## The label, unit and tooltip for the control as drawn, without its window's value.
  Words[option]

func windowRow(w: AnalysisWindow; option: SpectrogramOption): OptionDoc =
  result = spectrogramWords(option)
  result.id = "spectrogram." & $w.id & "." & result.id
  result.available = true
  var args = ""
  case option
  of sgoFrame:
    result.value = boxNumber(w.params.windowMs)
    args = "plotParams (windowMs: " & WindowMsRange.words & ")"
  of sgoOverlap:
    result.value = boxNumber(w.params.overlap)
    args = "plotParams (overlap: " & OverlapRange.words & ")"
  of sgoFloor:
    result.value = boxNumber(w.params.floorDb)
    args = "plotParams (floorDb: " & FloorDbRange.words & ")"
  of sgoMap:
    result.value = $w.params.colourMap
    args = "plotParams (colourMap: " & colourMapWords() & ")"
  of sgoReset:
    let b = builtin(avSpectrogram, AnalysisParams())
    result.refused = resetRefused("windowMs " & boxNumber(b.windowMs) & ", overlap " &
      boxNumber(b.overlap) & ", floorDb " & boxNumber(b.floorDb) & ", colourMap \"" &
      $b.colourMap & "\"")
  of sgoFreeze:
    result.value = if w.frozen: "on" else: "off"
    args = "plotFrozen (true or false)"
  if option != sgoReset:
    result.change = w.plotChange(args)

func spectrogramDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open Spectrogram window, in window order.
  for w in st.plots:
    if w.view == avSpectrogram:
      for option in SpectrogramOption:
        result.add w.windowRow(option)
