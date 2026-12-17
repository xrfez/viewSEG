## Labels and tooltips for the Spectrogram controls and its named `spectrogramOptions` read.
## Each window has the same rows in draw order, identified by its analysis window ID.

import std/strutils
import command, optiondocs, spectrumdocs, state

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
  sgoOverlap: OptionDoc(id: "overlap", label: "ms  overlap", unit: "%",
    explain: "How much a frame overlaps the next, % (0 to 95)"),
  sgoFloor: OptionDoc(id: "floor", label: "%  floor", unit: "dB",
    explain: "The lowest dB drawn: the colour map's low end (0 dB is the largest amplitude)"),
  sgoMap: OptionDoc(id: "map", label: "Colour map", explain: "The colour map, as density's"),
  sgoReset: OptionDoc(id: "reset", label: "Reset options",
    explain: "Back to the built-in options for this kind of plot. They are then what a " &
      "new window of this kind opens with"),
  sgoFreeze: OptionDoc(id: "freeze", label: "Freeze", explain: "Freeze: " & FreezeSentence)]

func spectrogramWords*(option: SpectrogramOption): OptionDoc {.inline.} =
  ## The label, unit and tooltip for the control as drawn, without its window's value.
  Words[option]

func numberText(value: float64): string =
  # The input boxes use nine significant digits.
  result = formatFloat(value, ffDefault, 9)
  result.trimZeros()

func windowRow(w: AnalysisWindow; option: SpectrogramOption): OptionDoc =
  result = spectrogramWords(option)
  result.id = "spectrogram." & $w.id & "." & result.id
  result.available = true
  var args = ""
  case option
  of sgoFrame:
    result.value = numberText(w.params.windowMs)
    args = "plotParams (windowMs: " & WindowMsRange.words & ")"
  of sgoOverlap:
    result.value = numberText(w.params.overlap)
    args = "plotParams (overlap: " & OverlapRange.words & ")"
  of sgoFloor:
    result.value = numberText(w.params.floorDb)
    args = "plotParams (floorDb: " & FloorDbRange.words & ")"
  of sgoMap:
    result.value = $w.params.colourMap
    args = "plotParams (colourMap: \"" & $cmGrey & "\", \"" & $cmRedWhiteBlue & "\", \"" &
      $cmViridis & "\" or \"" & $cmRedBlack & "\")"
  of sgoReset:
    result.refused = "No reset command. Use `plot display` to set the four `plotParams` fields."
  of sgoFreeze:
    result.value = if w.frozen: "on" else: "off"
    args = "plotFrozen (true or false)"
  if option != sgoReset:
    result.change = "command \"" & $ckPlotDisplay & "\": plot (the window's id: " & $w.id &
      "), " & args & ". Requires change."

func spectrogramDocs*(st: AppState): seq[OptionDoc] =
  ## The controls of each open Spectrogram window, in window order.
  for w in st.plots:
    if w.view == avSpectrogram:
      for option in SpectrogramOption:
        result.add w.windowRow(option)
