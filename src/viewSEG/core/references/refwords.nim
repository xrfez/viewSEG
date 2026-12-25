## The reference archive's words: labels, lengths and intervals as a window says
## them, and the record-reference rule's descriptions and checks. Nothing here
## reads or writes a file. `core/references` re-exports every name but
## `numberText`, which the archive's own error messages and the SEG-Y header text
## share with these words.

import std/[math, strutils]
import processSEG/core/types
from ../geophonefix import LowestKnown, ReferenceLowest
import ../reffilter
import refmodel


func lawTitle*(law: ReferenceLaw): string =
  ## The sweep type as a name starts: "Linear", "dB/octave".
  case law
  of rlLinear: "Linear"
  of rlExponential: "Exponential"
  of rlDbPerOctave: "dB/octave"
  of rlDbPerHz: "dB/Hz"

func plainFieldFormat*(v: float64): string =
  ## The printf format a Generate field shows `v` with: a plain decimal,
  ## never scientific notation.
  if v.isNaN or v.classify in {fcInf, fcNegInf} or abs(v) >= 1e15: return "%.6f"
  let a = abs(v)
  if a == 0 or abs(v - round(v)) <= 1e-9 * max(1.0, a): return "%.0f"
  for d in 1 .. 6:
    let scale = pow(10.0, float64(d))
    if abs(v * scale - round(v * scale)) <= 1e-4 * max(1.0, a):
      return "%." & $d & "f"
  "%.6f"

func plainFieldText*(v: float64): string =
  ## `v` as a Generate field shows it: a plain number ("60000", "0.5",
  ## "-10"), never scientific notation.
  if v.isNaN: return "nan"
  if v.classify == fcInf: return "inf"
  if v.classify == fcNegInf: return "-inf"
  let fmt = plainFieldFormat(v)
  var prec = 6
  if fmt.len > 3 and fmt[0] == '%' and fmt[^1] == 'f':
    try: prec = parseInt(fmt[2 ..< fmt.high])
    except ValueError: discard
  result = formatFloat(v, ffDecimal, prec)
  if result.endsWith('.'): result.setLen result.len - 1

func numberText*(x: float64): string =
  ## `x` as the archive's words and messages write a number: "none" for NaN, a whole
  ## number without a fraction, otherwise up to three decimals without trailing zeros.
  if x.isNaN: "none"
  elif abs(x - round(x)) < 1e-6 * max(1.0, abs(x)) and abs(x) < 1e9:
    $int(round(x))
  else:
    var s = formatFloat(x, ffDecimal, 3)
    while s.len > 1 and s[^1] == '0': s.setLen s.len - 1
    if s[^1] == '.': s.setLen s.len - 1
    s

func msWords*(ms: float64): string {.inline.} =
  ## A sample interval in the sentence a plot says when it refuses one.
  numberText(ms)

func groupedText(x: float64): string =
  ## `numberText(x)` with its whole part's thousands apart: "11 999", "12 000.5".
  let t = numberText(x)
  let dot = t.find('.')
  let whole = if dot < 0: t else: t[0 ..< dot]
  let neg = whole.startsWith("-")
  result = (if neg: "-" else: "") & insertSep(if neg: whole[1 .. ^1] else: whole, ' ')
  if dot >= 0: result.add t[dot .. ^1]

func traceLengthMs*(samples: int; dtMs: float64): float64 {.inline.} =
  ## The length of `samples` samples `dtMs` apart: each stands for one interval, so
  ## 12 000 samples at 1 ms are 12 000 ms (their times run 0 to 11 999).
  float64(samples) * dtMs

func lengthWords*(samples: int; dtMs: float64): string =
  ## "12 000 samples at 1 ms = 12 000 ms (12 s)": what a trace of `samples` samples at
  ## `dtMs` is, the sum written out (the seconds only from a second on).
  let ms = traceLengthMs(samples, dtMs)
  result = groupedText(float64(samples)) & " samples at " & numberText(dtMs) & " ms = " &
    groupedText(ms) & " ms"
  if ms >= 1000: result.add " (" & groupedText(ms / 1000) & " s)"

func lengthTip*(length, dtMs: float64; mustBeWhole: bool): string =
  ## What a typed length means, for the field's tooltip: samples × interval (12 000 ms at
  ## 1 ms is 12 000 samples, the first at 0 ms and the last at 11 999 ms), the count now
  ## typed, and what happens to a length that is not a whole number of intervals.
  result = "A length is the number of samples times the interval: 12 000 ms at 1 ms is " &
    "12 000 samples, the first at 0 ms and the last at 11 999 ms."
  let n = samplesInLength(length, dtMs)
  if n > 0:
    result.add " Now: " & groupedText(float64(n)) & " samples at " & numberText(dtMs) &
      " ms, the last at " & groupedText(float64(n - 1) * dtMs) & " ms."
  result.add (if mustBeWhole: " The length must be a whole number of intervals."
    else: " A length that is not a whole number of intervals is cut down to whole samples.")

func rangeWords*(fromMs, toMs: float64; samples: int; dtMs: float64): string =
  ## "0 to 11 999 ms: 12 000 samples at 1 ms = 12 000 ms (12 s)": the times of the first
  ## and last sample taken (both included), then what they add up to.
  groupedText(fromMs) & " to " & groupedText(toMs) & " ms: " & lengthWords(samples, dtMs)

const ProjectRefWords* = "the project's reference"
  ## The name of the reference stored in the project, as the sentences about a reference say it.

func intervalRefusal*(refMs, fileMs: float64; whose = ProjectRefWords): string =
  ## What a plot says instead of drawing, when the reference's sample
  ## interval is not the file's. Nothing is resampled. `whose` names the reference: the
  ## project's, or the record's own ("the recorded reference", "the aux reference").
  whose & " is " & msWords(refMs) & " ms, this file is " & msWords(fileMs) & " ms"

const NoFilePilot* = "Open a file: the trace is taken from the record on show."
  ## what the pilot's windows say when no file is open (the Generate dialog's preview, a
  ## reference's window, a correlation against it)

const NoReferenceChosen* = "No reference is chosen. Choose one in References."
  ## A cross-correlation with no reference selected in References.

const NoneChoiceLabel* = "None"
  ## The References control that selects no reference.

const NoneChoiceTip* =
  "Vibrator plots then use the recorded reference, or the aux reference. A correlation needs " &
    "the project's reference."
  ## What that control says: vibrator plots use the recorded reference, or the aux reference; a correlation does not.

func referenceGone*(name: string): string =
  ## A cross-correlation whose chosen reference is not in the archive.
  "The project's reference \"" & name & "\" is no longer in the archive."

func lengthRule*(refLen, traceLen: int; whose = ProjectRefWords): string =
  ## How a plot uses a reference whose length is not the trace's (the longer side sets the
  ## length, the shorter is zero-padded; a longer reference is not cut). `whose` names the
  ## reference, as in `intervalRefusal`; the sentence says it is the same rule as for the
  ## other kind. "" when the lengths match.
  let same = if whose == ProjectRefWords: "the recorded reference, or the aux reference"
             else: "the project's reference"
  if refLen > traceLen:
    whose & " is longer than the trace and is not cut (the same rule as " & same &
      ": the shorter side is zero-padded)"
  elif refLen < traceLen:
    whose & " is shorter than the trace: it is zero-padded (the same rule as " & same & ")"
  else:
    ""

func defaultGenerateName*(g: GeneratedReference): string =
  ## "Linear 8-80 Hz 8 s", from the parameters.
  lawTitle(g.law) & " " & numberText(g.f1Hz) & "-" & numberText(g.f2Hz) & " Hz " &
    numberText(g.durationMs / 1000) & " s" & filterNameSuffix(g.filter)

func pilotWords*(aux: bool; trace: int): string =
  ## Which trace a pilot of the record takes, as the dialog says it.
  if aux: "auxiliary trace " & $trace else: "trace " & $trace & " of the record"

func defaultPilotName*(r: PilotRule): string =
  ## "aux 1, 12000 ms from 0 ms", from the rule: a length, then where it starts.
  (if r.aux: "aux " else: "trace ") & $r.trace & ", " & numberText(r.spanMs) &
    " ms from " & numberText(r.startMs) & " ms" &
    (if r.phaseDeg == 180: ", 180 deg phase" else: "")

func pilotProblem*(r: PilotRule): string =
  ## Why `r` names no pilot; "" when it does (the name is judged apart).
  if r.trace < 1: "a trace is numbered from 1"
  elif r.startMs.isNaN or r.startMs < 0 or r.startMs == Inf:
    "the start is 0 ms or later"
  elif not (r.spanMs > 0 and r.spanMs < Inf): "the length must be more than 0 ms"
  elif r.phaseDeg != 0 and r.phaseDeg != 180: "the phase of a recorded trace is 0 or 180 degrees"
  else: ""

func pilotRuleOf*(e: ReferenceEntry): PilotRule =
  ## The rule a pilot entry stores.
  PilotRule(name: e.name, aux: e.origin.pilotAux, trace: e.origin.trace,
    startMs: e.origin.fromMs, spanMs: e.origin.spanMs, phaseDeg: e.origin.pilotPhaseDeg)

func isPilot*(e: ReferenceEntry): bool {.inline.} =
  ## A pilot taken from the record: a rule with no samples and no file.
  not e.origin.generated and e.origin.pilot

func recordSentence*(record: string): string =
  ## The record's name as a sentence starts: "FFID 5", "Record 3".
  if record.len == 0: "The record" else: capitalizeAscii(record)

func pickPilotTrace*(r: PilotRule; isAux: openArray[bool]; record: string):
    tuple[at: int; problem: string] =
  ## Which trace of a record `r` takes. `isAux` says, for each of the
  ## record's traces in file order, whether it is an auxiliary one. `at` is
  ## the index among them, -1 with a `problem` naming `record` when it has
  ## no such trace. No fallback to another trace.
  result.at = -1
  if r.trace < 1:
    result.problem = pilotProblem(r)
    return
  if r.aux:
    var seen = 0
    for i, a in isAux:
      if a:
        inc seen
        if seen == r.trace:
          result.at = i
          return
    result.problem = recordSentence(record) & " has " & (
      if seen == 0: "no auxiliary trace"
      elif seen == 1: "only 1 auxiliary trace"
      else: "only " & $seen & " auxiliary traces") & ", not an auxiliary trace " & $r.trace & "."
  elif r.trace <= isAux.len:
    result.at = r.trace - 1
  else:
    result.problem = recordSentence(record) & " has " & $isAux.len & " trace" &
      (if isAux.len == 1: "" else: "s") & ", not a trace " & $r.trace & "."

func generatedTopHz*(e: ReferenceEntry): float64 =
  ## The end frequency of a generated reference (the higher of its two), the edge of the
  ## distortion band when no top is typed; NaN for a stored trace.
  if e.origin.generated: max(e.origin.f1Hz, e.origin.f2Hz) else: NaN

func generatedLowestHz*(e: ReferenceEntry): float64 =
  ## The lowest frequency of a generated reference (the lower of its two, a downsweep's end);
  ## NaN for a stored trace, which does not state it.
  if e.origin.generated: min(e.origin.f1Hz, e.origin.f2Hz) else: NaN

func lowestOf*(index: ReferenceIndex; id: string; loaded: bool): ReferenceLowest =
  ## The lowest frequency the reference `id` of `index` gives ("": none is chosen), or why it
  ## gives none; `loaded`: the archive has been read.
  if id.len == 0: result = ReferenceLowest(known: lkNone)
  elif not loaded: result = ReferenceLowest(known: lkReading)
  else:
    let at = index.findId(id)
    if at < 0: result = ReferenceLowest(known: lkGone)
    else:
      let hz = generatedLowestHz(index.entries[at])
      result = if hz.isNaN: ReferenceLowest(known: lkRecorded)
               else: ReferenceLowest(known: lkGenerated, hz: hz)

func frequencyText*(e: ReferenceEntry): string =
  ## The frequency range, for a generated reference; "" for a stored trace.
  if e.origin.generated:
    numberText(e.origin.f1Hz) & "-" & numberText(e.origin.f2Hz) & " Hz"
  else:
    ""

func sourceText*(e: ReferenceEntry): string =
  ## Where the row's samples came from, in one line.
  if e.origin.generated:
    "generated, " & lawTitle(e.origin.law)
  elif e.origin.pilot:
    "trace of each record: " & pilotWords(e.origin.pilotAux, e.origin.trace) &
      (if e.origin.pilotPhaseDeg == 180: ", 180 deg phase" else: "")
  else:
    let rec = if e.origin.record.isNaN: "none" else: numberText(e.origin.record)
    e.origin.fileName & " rec " & rec & " tr " & $e.origin.trace

func lengthText*(e: ReferenceEntry): string =
  ## The length in time, and the sample count: the stored samples times their interval (12 000
  ## samples at 1 ms: "12000 ms"), also for a generated sweep, so that the text never
  ## contradicts the count (a sweep stored by an older version has 12 001 samples: "12001 ms").
  if e.isPilot: return numberText(e.origin.spanMs) & " ms (of each record)"
  let ms = if e.intervalUs > 0 and e.samples > 0:
             traceLengthMs(e.samples, e.intervalUs / 1000)
           elif e.origin.generated and e.origin.durationMs > 0: e.origin.durationMs
           else:
             0.0
  numberText(ms) & " ms (" & $e.samples & ")"

func lengthSaid*(index: ReferenceIndex; id: string): string =
  ## ": 12 000 samples at 1 ms = 12 000 ms (12 s)" for the entry `id` of `index`, as the
  ## messages after a store or a generate end; "" when it is not there. Always the stored
  ## samples times their interval.
  for e in index.entries:
    if e.id == id and e.samples > 0 and e.intervalUs > 0:
      return ": " & lengthWords(e.samples, e.intervalUs / 1000)

func intervalText*(e: ReferenceEntry): string =
  ## The sample interval as the archive table shows it: "the record's" for a
  ## rule taken from each record, otherwise the stored interval in milliseconds,
  ## or "none" when the entry has none.
  if e.isPilot: return "the record's"
  if e.intervalUs > 0: numberText(e.intervalUs / 1000) & " ms" else: "none"
