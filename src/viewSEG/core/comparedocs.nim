## The Compare two traces window's controls and help, shared by the window and
## the named compareOptions read.

import std/math
import command, optiondocs, phasepicture, state

type
  CompareOption* = enum                     ## The controls in draw order, including the phase menu.
    cpoSwap = "swap"                        ## Exchange A and B.
    cpoClearA = "clear.a"                   ## Empty A.
    cpoClearB = "clear.b"                   ## Empty B.
    cpoClearBoth = "clear.both"             ## Empty both slots.
    cpoDifference = "difference"            ## Show B minus A.
    cpoShiftPeak = "shift.peak"             ## Align by the correlation peak.
    cpoTyped = "shift.typed"                ## Enable or clear the typed shift.
    cpoShiftMs = "shift.ms"                 ## The typed shift in milliseconds.
    cpoMatch = "match.rms"                  ## Match B's RMS to A's.
    cpoFlip = "flip"                        ## Reverse B's polarity in the comparison.
    cpoFrom = "from"                        ## Start of the time window.
    cpoTo = "to"                            ## End of the time window.
    cpoWhole = "whole"                      ## Use both traces' full time span.
    cpoPhase = "phase"                      ## Choose the phase picture.
    cpoUnwrapped = "phase.unwrapped"        ## Follow the phase along frequency.
    cpoMagnitude = "phase.magnitude"        ## Show the magnitude of the phase.
    cpoSigned = "phase.signed"              ## Show signed phase.
    cpoDelayRemoved = "phase.delay.removed" ## Remove the best-fit pure delay.

const
  DisplayChange = "command \"" & $ckCompareDisplay & "\": in compareShow from " &
    "compareOptions.compareShow, "
  ClearChange = "command \"" & $ckClearCompare & "\": compareSlot "
  PhaseOptions: array[PhasePicture, CompareOption] =
    [cpoUnwrapped, cpoMagnitude, cpoSigned, cpoDelayRemoved]
  Words: array[CompareOption, OptionDoc] = [
    cpoSwap: OptionDoc(label: "Swap", explain: "Exchange traces A and B.",
      change: "command \"" & $ckSwapCompare & "\"."),
    cpoClearA: OptionDoc(label: "Clear A", explain: "Empty slot A.",
      change: ClearChange & "\"A\"."),
    cpoClearB: OptionDoc(label: "Clear B", explain: "Empty slot B.",
      change: ClearChange & "\"B\"."),
    cpoClearBoth: OptionDoc(label: "Clear both", explain: "Empty slots A and B.",
      change: ClearChange & "\"both\"."),
    cpoDifference: OptionDoc(label: "Difference (B − A)",
      explain: "Draw B minus A when both traces share a sample grid.",
      change: DisplayChange & "set difference (true or false)."),
    cpoShiftPeak: OptionDoc(label: "Shift B by the correlation peak",
      explain: "Line up B with A by the correlation peak when there is a clear match. " &
        "A typed shift takes precedence.",
      change: DisplayChange & "set shiftPeak (true or false)."),
    cpoTyped: OptionDoc(label: "Shift B by",
      explain: "Use a typed shift in milliseconds.",
      change: DisplayChange & "set shiftMs to a number, or null to clear it."),
    cpoShiftMs: OptionDoc(label: "ms", unit: "ms",
      explain: "A positive shift moves B earlier, a negative one later (whole samples)",
      change: DisplayChange & "set shiftMs to a number, or null to clear it."),
    cpoMatch: OptionDoc(label: "Match amplitudes (RMS)",
      explain: "Scale B to match A's RMS amplitude over the time window.",
      change: DisplayChange & "set matchRms (true or false)."),
    cpoFlip: OptionDoc(label: "Flip B's polarity",
      explain: "Reverse B's polarity in the comparison.",
      change: DisplayChange & "set flip (true or false)."),
    cpoFrom: OptionDoc(label: "From ms", unit: "ms",
      explain: "Start the comparison at this time in milliseconds.",
      change: DisplayChange & "set fromMs to a number or null for the start of the span."),
    cpoTo: OptionDoc(label: "To ms", unit: "ms",
      explain: "End the comparison at this time in milliseconds.",
      change: DisplayChange & "set toMs to a number or null for the end of the span."),
    cpoWhole: OptionDoc(label: "Whole", explain: "Use the full time span of the two traces.",
      change: DisplayChange & "set fromMs and toMs to null."),
    cpoPhase: OptionDoc(label: "Phase", explain: PhaseHelp,
      change: DisplayChange & "set phasePicture."),
    cpoUnwrapped: OptionDoc(label: $ppUnwrapped, explain: PhaseMeaning[ppUnwrapped],
      change: DisplayChange & "set phasePicture to \"" & $ppUnwrapped & "\"."),
    cpoMagnitude: OptionDoc(label: $ppMagnitude, explain: PhaseMeaning[ppMagnitude],
      change: DisplayChange & "set phasePicture to \"" & $ppMagnitude & "\"."),
    cpoSigned: OptionDoc(label: $ppSigned, explain: PhaseMeaning[ppSigned],
      change: DisplayChange & "set phasePicture to \"" & $ppSigned & "\"."),
    cpoDelayRemoved: OptionDoc(label: $ppDelayRemoved, explain: PhaseMeaning[ppDelayRemoved],
      change: DisplayChange & "set phasePicture to \"" & $ppDelayRemoved & "\".")]

func compareOption*(picture: PhasePicture): CompareOption {.inline.} =
  ## The row for this choice in the phase menu.
  PhaseOptions[picture]

func compareLabel*(option: CompareOption): string {.inline.} =
  ## The words the control draws as its label.
  Words[option].label

func compareTip*(option: CompareOption; picture = ppUnwrapped): string =
  ## The control's tooltip. The phase chooser includes the selected picture.
  let row = Words[option]
  if option == cpoPhase:
    result = row.label & ": " & picture.compareOption.compareLabel & ". " & row.explain
  else:
    result = row.explain

func onOff(on: bool): string {.inline.} =
  if on: "on" else: "off"

func timeValue(ms: float64; automatic: string): string {.inline.} =
  if ms.isNaN: automatic else: $ms

func compareDocs*(st: AppState): seq[OptionDoc] =
  ## The controls in draw order. Slot actions and display choices are available
  ## with any number of traces. Display values come from compareOptions.compareShow.
  let opt = st.compareOptions
  let a = st.compareChip(cwA)
  let b = st.compareChip(cwB)
  for option in CompareOption:
    var row = Words[option]
    row.id = "compare." & $option
    row.explain = option.compareTip(opt.phasePicture)
    row.available = true
    row.value = case option
      of cpoSwap, cpoClearBoth: a & " | " & b
      of cpoClearA: a
      of cpoClearB: b
      of cpoDifference: onOff(opt.difference)
      of cpoShiftPeak: onOff(opt.shiftPeak)
      of cpoTyped: onOff(not opt.shiftMs.isNaN)
      of cpoShiftMs: timeValue(opt.shiftMs, "off")
      of cpoMatch: onOff(opt.matchRms)
      of cpoFlip: onOff(opt.flip)
      of cpoFrom: timeValue(opt.fromMs, "start of span")
      of cpoTo: timeValue(opt.toMs, "end of span")
      of cpoWhole: onOff(opt.fromMs.isNaN and opt.toMs.isNaN)
      of cpoPhase: $opt.phasePicture
      of cpoUnwrapped..cpoDelayRemoved: onOff(option == opt.phasePicture.compareOption)
    result.add row
