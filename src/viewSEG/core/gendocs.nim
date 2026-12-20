## Labels and tooltips for the Generate a reference dialog.

import command, optiondocs, references

type
  GenerateOption* = enum ## Controls in draw order, including alternatives for the chosen source.
    goSource = "generate.source"
    goName = "generate.name"
    goStart = "generate.f1"
    goEnd = "generate.f2"
    goLength = "generate.length"
    goInterval = "generate.dt"
    goAmplitude = "generate.amplitude"
    goLaw = "generate.law"
    goBoost = "generate.boost"
    goShape = "generate.shape"
    goBeta = "generate.beta"
    goSigma = "generate.sigma"
    goExponent = "generate.exponent"
    goTaperStart = "generate.taper0"
    goTaperEnd = "generate.taper1"
    goPhase = "generate.phase"
    goFilter = "generate.filter.kind"
    goLinearBy = "generate.filter.by.linear"
    goMinimumBy = "generate.filter.by.minimum"
    goCoefficients = "generate.filter.coef"
    goTaps = "generate.filter.taps"
    goFamily = "generate.filter.family"
    goHigh = "generate.filter.high"
    goHighSlope = "generate.filter.highslope"
    goHighOrder = "generate.filter.highorder"
    goLow = "generate.filter.low"
    goLowSlope = "generate.filter.lowslope"
    goLowOrder = "generate.filter.loworder"
    goRipple = "generate.filter.ripple"
    goLinearDelay = "generate.filter.shift.linear"
    goCalcDelay = "generate.filter.shiftcalc"
    goMinimumDelay = "generate.filter.shift.minimum"
    goSuggestedDelay = "generate.filter.usesuggested"
    goRecordKind = "generate.record.kind"
    goRecordNumber = "generate.record.n"
    goRecordStart = "generate.record.start"
    goRecordLength = "generate.record.length"
    goRecordPhase = "generate.record.phase"
    goGenerate = "generate.ok"
    goCancel = "generate.cancel"

const
  GenerateSources* = ["Sweep settings", "A trace of the record"]
    ## The Source entries, in draw order.
  GenerateFilterKinds*: array[RefFilterKind, string] = ["None", "Linear phase", "Minimum phase"]
    ## The Filter entries, indexed by filter kind.
  FilterFamilyLabel = "Family"
  GenerateDefinitions*: array[RefFilterKind, string] = ["", "Design", FilterFamilyLabel]
    ## The Defined by choices paired with Coefficients. No choice is shown for rfNone.
  GenerateTraceKinds*: array[bool, string] = ["Trace of the record", "Auxiliary trace"]
    ## The Which trace entries, indexed by whether the trace is auxiliary.
  GenerateRecordPhases*: array[0..1, string] = ["0 degrees", "180 degrees (polarity reversed)"]
    ## The recorded Phase entries for 0 and 180 degrees.

func generateWords*(option: GenerateOption; length = 0.0; dtMs = 0.0): OptionDoc =
  ## Returns the control's label and tooltip. A length field also describes the sample
  ## count when its draft length and interval are supplied.
  const
    DefinedBy = "Defined by"
    DefinitionTip = "Type or paste the filter's coefficients (its taps), or give the filter by "
    Delay = "Delay (samples)"
  template words(title, text: string; units = ""): OptionDoc =
    OptionDoc(label: title, explain: text, unit: units)
  result = case option
    of goSource: words("Source", "Make a sweep from its settings, or store a rule that " &
      "takes a trace from each record.")
    of goName: words("Name", "Name the reference. The dialog fills in a name until you edit it.")
    of goStart: words("Start frequency (Hz)", "The frequency at the start of the sweep.", "Hz")
    of goEnd: words("End frequency (Hz)", "The frequency at the end of the sweep.", "Hz")
    of goLength: words("Length (ms)", lengthTip(length, dtMs, true), "ms")
    of goInterval: words("Sample interval (ms)", "The time between samples of the sweep.", "ms")
    of goAmplitude: words("Amplitude", "The amplitude scale of the sweep.")
    of goLaw: words("Type", "How the frequency changes from start to end.")
    of goBoost: words("Boost (dB)", "The boost used by the selected sweep type.", "dB")
    of goShape: words("Shape", "The shape of the ramp at each end of the sweep.")
    of goBeta: words(taperParamLabel(tpKaiser), "Kaiser beta, from 0 to 50")
    of goSigma: words(taperParamLabel(tpGaussian), "Gaussian sigma, in ramp lengths, above 0")
    of goExponent: words(taperParamLabel(tpPower),
      "Power exponent, above 0; 1 is a linear ramp")
    of goTaperStart: words("Taper start (ms)", "The length of the ramp at the start.", "ms")
    of goTaperEnd: words("Taper end (ms)", "The length of the ramp at the end.", "ms")
    of goPhase: words("Start phase (deg)", "Degrees. 180 reverses the polarity", "degrees")
    of goFilter: words("Filter",
      "None leaves the sweep as it is. Linear phase and minimum phase pass the generated " &
      "sweep through the recorder's filter, then back out its delay by a bulk shift of whole " &
      "samples, so that the reference matches what the recorder wrote. Every value is typed " &
      "here: nothing is read from a file's headers. Only a generated reference is filtered: " &
      "one stored from a record already went through the recorder's filter.")
    of goLinearBy: words(DefinedBy, DefinitionTip & "its number of taps, cutoffs and slopes.")
    of goMinimumBy: words(DefinedBy,
      DefinitionTip & "its type, order and cutoff (Butterworth or Chebyshev).")
    of goCoefficients: words("Coefficients",
      "One number per line, or separated by spaces or commas; a line's text after # is a " &
      "comment. The filter is used as typed: its gain and delay are the coefficients'.")
    of goTaps: words("Number of taps",
      "The filter's length: an odd number (it delays by (taps - 1) / 2 samples, a whole " &
      "number). Up to 2047.", "samples")
    of goFamily: words(FilterFamilyLabel, "Choose the minimum-phase filter family.")
    of goHigh: words("High-cut (Hz)", "The upper cutoff frequency. 0 Hz switches it off.", "Hz")
    of goHighSlope: words("High-cut slope (dB/oct)",
      "The roll-off in dB per octave above the cutoff (the gain is -3 dB at the cutoff). " &
      "A filter of N taps cannot roll off faster than its length allows.", "dB/oct")
    of goHighOrder: words("High-cut order",
      "The number of poles; the roll-off is 6 dB per octave for each. Up to 32.")
    of goLow: words("Low-cut (Hz)", "The lower cutoff frequency. 0 Hz switches it off.", "Hz")
    of goLowSlope: words("Low-cut slope (dB/oct)", "0 Hz switches a cut off.", "dB/oct")
    of goLowOrder: words("Low-cut order", "0 Hz switches a cut off.")
    of goRipple: words("Ripple (dB)",
      "The passband ripple; the cutoff is where the gain leaves it. From 0.001 to 12 dB.", "dB")
    of goLinearDelay: words(Delay,
      "The delay to back out, in whole samples. It is floor((taps - 1) / 2) from the " &
      "number of taps, until you type another value.", "samples")
    of goMinimumDelay: words(Delay,
      "The recorder's bulk delay, which it backs out by moving the data earlier by this " &
      "many whole samples. Type the recorder's number: a minimum-phase filter's delay " &
      "depends on frequency, so only the recorder's own shift matches its data.", "samples")
    of goCalcDelay: words("Use (taps - 1) / 2", "Use the delay calculated from the number of taps.")
    of goSuggestedDelay: words("Use it",
      "A suggestion only, from the filter you typed (the least-squares delay over the " &
      "sweep's band). It is not used unless you press this or type it.")
    of goRecordKind: words("Which trace",
      "An auxiliary trace is counted among the record's auxiliary traces " &
      "(a time break, an aux reference, a monitor); on a vibrator record every trace is a " &
      "channel and the recorded reference is one of them. A trace of the record is counted " &
      "among all of its traces, in file order. Each record uses its own, by this rule.")
    of goRecordNumber: words("Number (from 1)", "The number of the trace in the chosen order.")
    of goRecordStart: words("Start (ms)", "The time of the first sample taken.", "ms")
    of goRecordLength: words("Length (ms)",
      "The window from Start for Length, cut to the end of the trace. The whole " &
      "trace is filled in while a file is open. " & lengthTip(length, dtMs, false), "ms")
    of goRecordPhase: words("Phase",
      "A recorded trace takes 0 or 180 degrees; 180 reverses its polarity, after the " &
      "trace is taken (as recorded, reversed when the trace is, never with a filter or the " &
      "plot's settings) and cut. A trace you also reversed on the plot is turned twice: back " &
      "as recorded.", "degrees")
    of goGenerate: words("Generate", "Store the sweep or the trace rule in the reference archive.")
    of goCancel: words("Cancel", "Close without storing a reference.")
  result.id = $option

func generateDocs*(archiveProblem: string): array[GenerateOption, OptionDoc] =
  ## Returns the control rows with no draft values. Generate requires an archive in force.
  ## The other controls can be reached through the dialog's source and filter choices.
  for option in GenerateOption:
    result[option] = generateWords(option)
    result[option].available = true
    result[option].refused = "Only the user can edit the draft in the Generate dialog."
  result[goCancel].refused = "Only the user can dismiss this dialog."
  result[goGenerate].refused = ""
  result[goGenerate].available = archiveProblem.len == 0
  result[goGenerate].whyNot = archiveProblem
  result[goGenerate].change = "command \"" & $ckGenerateReference & "\" with your refGenerate " &
    "for a sweep, or \"" & $ckPilotReference & "\" with your refFromRecord for a trace rule. " &
    "Requires keep."
