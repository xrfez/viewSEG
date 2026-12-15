## A reference archive: named traces kept so a plot that needs a pilot can
## use one the file does not hold, or another than the file's.
##
## One archive is a folder of one-trace SEG-Y files (IEEE float, the sample
## interval in the trace header, the name in the textual header) and an
## index document, `index.nif`, in the format of the program's other
## documents. The folder is the project's `references` when a project is
## open, and the program's own (beside the file memory) otherwise. This
## module holds the document and the files. It reads and writes them, so
## a caller on the UI thread does not call the procs that do: a job does
## (`core/referencejobs`). What a dialog shows of an open file's index
## (`indexedSpan`) is already in memory.

import std/[math, os, strutils, times]
import parseSEG
import processSEG/fft/spectrum
import processSEG/vibroseis/[sweep, taper]
import processSEG/core/[types, workspace]
import cutfile, filesystem, nif, reffilter, threads, wiggle
export reffilter

const
  ReferencesFolder* = "references"
  ReferenceIndexName* = "index.nif"
  ReferenceVersion* = 1
  MaxReferenceName* = 120
  PerUserLockName* = "files.lock"
    ## the lock the other per-user documents use, beside their folder

export taper

type
  ReferenceLaw* = enum
    ## A sweep processSEG can make, as the Generate dialog offers it. A
    ## table sweep is not here: it needs a list of points, not two
    ## frequencies.
    rlLinear = "linear"
    rlExponential = "exponential"
    rlDbPerOctave = "dB/octave"
    rlDbPerHz = "dB/Hz"

  ReferenceOrigin* = object
    ## Where a reference's samples came from.
    case generated*: bool
    of false:
      fileName*: string       ## the seismic file's name, not its path
      record*: float64        ## the record number; NaN when the headers name none
      trace*: int             ## the trace, from 1, as the plot names it
      fromMs*, toMs*: float64
      pilot*: bool
        ## a rule, not samples: each record's own trace by `pilotAux`, `trace`
        ## (N from 1), `fromMs` and `spanMs`; there is no file and no sample
      pilotAux*: bool ## `pilot`: auxiliary trace N of the record; else trace N of it
      spanMs*: float64 ## `pilot`: the window's length
      pilotPhaseDeg*: float64 ## `pilot`: 180 turns the cut trace over; 0 (and older rules) not
    of true:
      law*: ReferenceLaw
      f1Hz*, f2Hz*: float64
      durationMs*, dtMs*: float64
      taperStartMs*, taperEndMs*: float64
      taperShape*: TaperShape = tpCos2
        ## the ramp's shape; an older archive leaves it out and gets cosine
        ## squared, which is what `initSweepTaper` uses
      taperParam*: float64 = NaN
        ## Kaiser beta, Gaussian sigma or the power exponent; NaN is the
        ## shape's default, and is not written (a document has no NaN)
      phaseDeg*: float64
        ## start phase in degrees; 0 starts at zero, and 180 reverses the polarity
      amplitude*: float64
      boostDb*: float64
      filter*: RefFilter
        ## the recording filter and shift the samples went through; an older archive
        ## leaves it out and gets none

  ReferenceEntry* = object
    ## One reference, as the index holds it. `missing` is not written: it
    ## is set when the SEG-Y file is not in the folder.
    id*: string
    name*: string
    intervalUs*: float64
    samples*: int
    origin*: ReferenceOrigin
    date*: string ## when it was stored, UTC, `yyyy-MM-ddTHH:mm:ssZ`
    file*: string ## its SEG-Y file's name in the folder
    missing*: bool
    blocked*: bool
      ## `file` is not a single name in the folder: the entry is said and
      ## never deleted, renamed, opened or copied through
    later*: seq[NifNode]

  ReferenceIndex* = object
    ## The archive's index. `problems` says what could not be used;
    ## `damaged` means the file was not a document (it is left as it was
    ## until a write moves it aside); `newer` means a later viewSEG wrote
    ## it (it is not overwritten).
    version*: int
    entries*: seq[ReferenceEntry]
    problems*: seq[string]
    damaged*: bool
    newer*: bool
    later*: seq[NifNode]

  StoredReference* = object
    ## What `store reference` names: a trace, a window of it, a name.
    name*: string
    trace*: int      ## a survey-wide trace id
    fromMs*: float64 ## the window's start; 0 the trace's start
    toMs*: float64   ## its end; below 0: the trace's end
    phaseDeg*: float64
      ## 0 (left out), or 180: the stored window is turned over, after the trace's own
      ## reversal is applied (no filter, nothing of the plot's)

  GeneratedReference* = object
    ## What `generate reference` names. `dtMs` 0: the file on show.
    ## `amplitude` 0: 1.
    name*: string
    law*: ReferenceLaw
    f1Hz*, f2Hz*: float64
    durationMs*, dtMs*: float64
    taperStartMs*, taperEndMs*: float64
    taperShape*: TaperShape = tpCos2
      ## the ramp's shape; left out, cosine squared (`initSweepTaper`)
    taperParam*: float64 = NaN
      ## Kaiser beta, Gaussian sigma or the power exponent; NaN: the shape's default
    phaseDeg*: float64
      ## start phase in degrees (`SweepSpec.startPhaseDeg`); 180 reverses the polarity
    amplitude*: float64
    boostDb*: float64
    filter*: RefFilter
      ## the recording filter and its bulk delay, applied to the sweep (only here:
      ## a reference stored from a record is never filtered); left out: none

  PilotRule* = object
    ## What a pilot taken from the record names: which trace of the record
    ## on show (an auxiliary one, or a numbered one), and the window cut from
    ## it. Stored as a rule: each record's own trace is used when this is
    ## the chosen reference.
    name*: string
    aux*: bool ## auxiliary trace N of the record; else trace N of the record
    trace*: int ## N, from 1
    startMs*: float64
    spanMs*: float64 ## more than 0
    phaseDeg*: float64
      ## 0, or 180 (the polarity reversed) after the cut; a recorded trace takes no other

  RefAct* = enum
    raListed = "listed"
    raStored = "stored"
    raGenerated = "generated"
    raRenamed = "renamed"
    raDeleted = "deleted"
    raCopied = "copied"
    raViewed = "viewed"
    raPilotShown = "record reference shown"
    raRuleStored = "rule stored"
    raFailed = "failed"

  IndexRepair* = enum
    ## What a store does with an index file that cannot be read or is damaged
    ## (read, but not an index).
    irNone
      ## an agent's store: one that cannot be read is refused (`IOError`), a damaged one is
      ## moved aside by the save (and left as it was when the save fails)
    irAsk
      ## a window's store: either is refused with `BrokenIndexError`, so the window can
      ## offer to overwrite it
    irOverwrite
      ## the user chose "Overwrite index": either is moved aside (`index.nif.damaged`) and
      ## a new index holds the stored reference alone

  BrokenIndexError* = object of IOError
    ## The archive's index file cannot be read or is damaged (a store asked
    ## with `irAsk`); the message says why.

  RefView* = object
    ## A window showing one reference: its samples against time, and its
    ## amplitude spectrum. Not a follow window: it shows that reference
    ## until it is closed.
    id*: int
    refId*: string
    name*: string
    gone*: bool
    note*: string
    waiting*: bool
    fromMs*: float64
    dtMs*: float64
    ys*: seq[float64]
    hz*: seq[float64]
    amps*: seq[float64]
    revision*: int
    record*: string ## a pilot of the record: the record it shows
    pilot*: PilotRule ## a pilot of the record: the rule (`pilot.trace` 0: not one)
    pilotTrace*: int ## a pilot of the record: the survey-wide trace id; -1 for none
    pilotFlip*: bool ## ... read with the trace's own reversal (R) on
    pilotShiftMs*: float64 ## ... and its stored time shift, in ms
    noFile*: bool ## a pilot's window waiting for a file: the one it showed was closed
    pilotTraceMs*: float64 ## ... the length of that whole trace, in ms
    pilotNote*: string ## ... what the plot's filters did to it, in words
    pilotFrom*, pilotTo*: float64 ## a pilot of the record: the window, in ms

  PilotPreview* = object
    ## The pilot the Generate dialog shows for the record on screen: what a
    ## rule would take, as a job read it. `key` is the ask it answers.
    key*: string
    record*: string ## the record it is from; "" when none
    waiting*: bool
    problem*: string ## why there is none; "" when there is one
    samples*: seq[float32]
    dtMs*: float64
    hz*, db*: seq[float64]
    note*: string ## what the plot's filters did to it, in words
    gen*: int ## bumps when the picture changes

  ReferenceNews* = object
    ## What a reference job posts.
    home*: string                 ## the archive folder it acted on
    main*: bool                   ## the program's own archive, listed beside a project's
    index*: ReferenceIndex
    act*: RefAct
    failure*: string
    id*: string
    name*: string
    window*: int                  ## raViewed: the window it is for
    record*: string               ## a pilot of the record: which record it is from
    pilotTrace*: int              ## ... its survey-wide trace id; -1 when there is none
    pilotFrom*, pilotTo*: float64 ## ... the window cut, in ms
    pilotTraceMs*: float64        ## ... the length of the whole trace, in ms
    note*: string                 ## a pilot of the record: what the plot's filters did to it
    key*: string                  ## raPilotShown: the ask it answers
    fromMs*: float64
    dtMs*: float64
    ys*: seq[float64]
    hz*: seq[float64]
    amps*: seq[float64]
    indexBroken*: bool
      ## raFailed: a window's store or generate met an index that cannot be read or is
      ## damaged (`BrokenIndexError`)

func referencesFolder*(home: string): string {.inline.} =
  ## The archive folder of a config folder or a project folder.
  home / ReferencesFolder

func indexPath*(folder: string): string {.inline.} =
  ## The index document of an archive folder.
  folder / ReferenceIndexName

func segyPath*(folder, file: string): string {.inline.} =
  folder / file

func findId*(index: ReferenceIndex; id: string): int =
  ## The entry named `id`, or -1.
  result = -1
  for i, e in index.entries:
    if e.id == id: return i

func findName*(index: ReferenceIndex; name: string): int =
  ## The entry whose name is `name`, or -1. Names are compared as given.
  result = -1
  for i, e in index.entries:
    if e.name == name: return i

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

func numberText(x: float64): string =
  ## `x` without a trailing fraction when it is a whole number.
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
  if e.isPilot: return "the record's"
  if e.intervalUs > 0: numberText(e.intervalUs / 1000) & " ms" else: "none"

func windowsDeviceName(file: string): bool =
  ## Whether `file` (with or without an extension) is a name Windows keeps for
  ## a device: `CON`, `NUL`, `COM1`, `LPT3` ...; opening one reaches the
  ## device, not a file.
  let stem = file.split('.', 1)[0].strip(leading = false).toUpperAscii
  stem in ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"] or
    (stem.len == 4 and stem[0 .. 2] in ["COM", "LPT"] and stem[3] in {'1' .. '9'})

func singleFileName*(file: string): bool =
  ## A single file name inside the archive folder: no separator, no "..",
  ## not absolute. A name such as `../outside.sgy` is not one. A colon is
  ## refused as well (on Windows `C:x` is a path on a drive's current folder
  ## and `a:b` a stream of a file), and so is a device name or a trailing dot
  ## or space (Windows drops them): the program writes `<id>.sgy` only.
  if file.len == 0 or file == "." or file == "..": return false
  if isAbsolute(file): return false
  for c in file:
    if c in {'/', '\\', ':', '\0'}: return false
  if file[^1] in {'.', ' '} or file.windowsDeviceName: return false
  ".." notin file

func archiveLockPath*(folder: string): string =
  ## The lock the other per-user documents of this archive's home use.
  folder.parentDir / PerUserLockName

func generateSettingsKey*(g: GeneratedReference): string =
  ## The settings a preview is for, so a result is shown only when it is the
  ## latest ask. The name is not part of it.
  $g.law & " " & $g.f1Hz & " " & $g.f2Hz & " " & $g.durationMs & " " & $g.dtMs & " " &
    $g.taperStartMs & " " & $g.taperEndMs & " " & $g.taperShape & " " & $g.taperParam &
    " " & $g.amplitude & " " & $g.boostDb & " " & $g.phaseDeg & " " & filterKey(g.filter)

func sweepTooLong*(g: GeneratedReference): string =
  ## Why `g` is too long for processSEG, in plain words; "" when it is not.
  ## Checked before any sweep is made.
  if not (g.dtMs > 0 and g.dtMs < Inf): return ""
  if not (g.durationMs == g.durationMs): return ""
  let steps = g.durationMs / g.dtMs
  if steps > float64(high(int32)):
    "a sweep of " & numberText(g.durationMs) & " ms at " & numberText(g.dtMs) &
      " ms is over 2³¹ samples"
  else: ""

func previewGenerate*(g: GeneratedReference): GeneratedReference =
  ## The sweep a preview draws: the whole of `g`, so both tapers are in the
  ## picture. A dense sweep is drawn as a min/max envelope (`columnEnvelope`),
  ## not by dropping samples.
  g

func timeStart*(e: ReferenceEntry): float64 =
  ## The first sample's time, from the archive: a stored window's From, or
  ## 0 for a generated sweep.
  if e.origin.generated: 0.0
  elif e.origin.fromMs == e.origin.fromMs: e.origin.fromMs
  else: 0.0

func storedSpan*(e: ReferenceEntry): tuple[fromMs, toMs: float64; where: string] =
  ## The file and trace a stored reference came from, and the time of its own first and
  ## last samples. A pilot rule, no samples, or no sample interval has no range (both times
  ## NaN). The times are the reference's own length, not a cut of another record: the first
  ## sample sits at `timeStart`, and the last is that plus `(samples - 1) × dt`.
  let where = if e.origin.fileName.len > 0: e.origin.fileName & ", trace " & $e.origin.trace
              else: e.name
  if e.isPilot or e.samples <= 0 or not (e.intervalUs > 0 and e.intervalUs < Inf):
    return (NaN, NaN, where)
  let start = timeStart(e)
  let dt = e.intervalUs / 1000.0
  (start, start + float64(e.samples - 1) * dt, where)

proc amplitudeOf*(samples: openArray[float32]; dtMs: float64): tuple[hz, amp: seq[float64]]
    {.gcsafe.} =
  ## The amplitude spectrum of `samples`, from processSEG. Empty when there
  ## is nothing to transform.
  if samples.len < 2 or not (dtMs > 0 and dtMs < Inf): return
  let sp = initSpectrumPlan(float32, dtMs, samples.len)
  var ws = workspace.initWorkspace()
  ws.reserve(sp.workspaceSize)
  var amp = newSeq[float32](sp.bins)
  var phase = newSeq[float32](sp.bins)
  sp.amplitudeInto(samples, amp, phase, ws)
  result.hz = newSeq[float64](sp.bins)
  result.amp = newSeq[float64](sp.bins)
  for k in 0 ..< sp.bins:
    result.hz[k] = sp.binHz(k)
    result.amp[k] = float64(amp[k])

proc nameProblem*(index: ReferenceIndex; name: string): string =
  ## Why `name` cannot be a new reference's; "" when it can.
  let n = name.strip
  if n.len == 0: "a reference needs a name"
  elif n.len > MaxReferenceName: "a reference's name is at most " & $MaxReferenceName &
    " characters"
  elif index.findName(n) >= 0: "a reference named \"" & n & "\" is already in the archive"
  else: ""

func indexedSpan*(f: ptr SeismicFile; trace: int): tuple[samples: int; intervalUs,
    sweepMs: float64] =
  ## What the store dialog shows of trace `trace`, from the index already in
  ## memory: the sample count, the sample interval (0 when the keys were not
  ## read), and the SEG-Y binary header's sweep length in ms (0 when the
  ## headers do not give one). Touches no file.
  if f == nil or trace notin 0 ..< f[].index.entries.len: return
  result.samples = int(f[].index.entries[trace].numSamples)
  if trace < f[].index.keys.len: result.intervalUs = f[].index.keys[trace].intervalUs
  if f[].index.kind == skSegy and f[].index.segy.binary.sweepLength > 0:
    result.sweepMs = float64(f[].index.segy.binary.sweepLength)

func cutRange*(count: int; intervalUs, fromMs, toMs: float64): Slice[int] =
  ## The indices `cutSamples` takes of `count` samples: those whose time is in `fromMs` ..
  ## `toMs` (`toMs` below 0: through the last sample). Empty (`a > b`) when none is.
  if count <= 0: return 1 .. 0
  if not (intervalUs > 0 and intervalUs < Inf): return 0 .. count - 1
  let dt = intervalUs / 1000
  let i0 = clamp(int(round(fromMs / dt)), 0, count)
  let i1 = if toMs < 0: count
           else: clamp(int(round(toMs / dt)) + 1, i0, count)
  i0 .. i1 - 1

func clampedTo*(toMs, lastMs, dtMs: float64): tuple[toMs: float64; clamped: bool] =
  ## A typed "to" time for a trace whose last sample is at `lastMs`: past that sample it
  ## becomes the last sample's time (`clamped`); a negative one (the trace's end) stays.
  if toMs > lastMs + dtMs / 2: (lastMs, true) else: (toMs, false)

proc cutSamples*(samples: openArray[float32]; intervalUs, fromMs, toMs: float64): seq[float32] =
  ## The samples whose time is in `fromMs` .. `toMs` (both ends kept when
  ## they fall on a sample). `toMs` below 0 keeps through the last sample.
  ## `intervalUs` must be positive; otherwise the samples are returned whole.
  let r = cutRange(samples.len, intervalUs, fromMs, toMs)
  result = newSeq[float32](max(r.b - r.a + 1, 0))
  for i in 0 ..< result.len: result[i] = samples[r.a + i]

func pilotStartIndex*(startMs, dtMs: float64): int {.inline.} =
  ## The index of the first sample of a pilot window that starts at `startMs`: the sample
  ## nearest that time (0 for a start before the trace).
  if not (dtMs > 0 and dtMs < Inf) or startMs.isNaN or startMs <= 0: 0
  elif startMs / dtMs > float64(high(int32)): high(int32)
  else: int(round(startMs / dtMs))

func placedPilot*(cut: seq[float32]; startMs, dtMs: float64): seq[float32] =
  ## A cut pilot at its place in time: zeros for the samples before its first one, which
  ## `cutPilot` took at `pilotStartIndex`, so the trace's time axis is the pilot's.
  result = newSeq[float32](pilotStartIndex(startMs, dtMs))
  result.add cut

func sweepStoreToMs*(sweepMs, dtMs: float64): float64 =
  ## The "To" the store dialog starts at for a file whose headers give a sweep of `sweepMs`:
  ## the time of the sweep's last sample, `(samples - 1) x dt` of `samplesInLength`, so that a
  ## sweep that is not a whole number of intervals (12 001 ms at 2 ms) never takes more than
  ## the header's length. 0 when the sweep is under one interval.
  max(float64(samplesInLength(sweepMs, dtMs) - 1) * dtMs, 0.0)

func turnedOver*(samples: openArray[float32]; r: PilotRule): seq[float32] =
  ## The samples of a cut pilot with the rule's phase applied: negated for 180 degrees (the
  ## polarity reversed, after the trace's own reversal and the cut), else copied.
  result = @samples
  if r.phaseDeg == 180:
    for v in result.mitems: v = -v

proc cutPilot*(samples: openArray[float32]; dtMs: float64; r: PilotRule; record: string):
    tuple[samples: seq[float32]; problem: string] =
  ## The window of a pilot trace `r` names: `r.spanMs / dtMs` samples (a length is N × dt:
  ## 12 000 ms at 1 ms is 12 000 samples, the last 11 999 ms after the first), from the
  ## sample nearest the start. A length that is not a whole multiple of `dtMs` is cut down
  ## to whole samples. Clipped to the trace's end; a window ending within one interval of the
  ## last sample (an old rule's length of 11 999 ms on 12 000 samples at 1 ms) takes the trace
  ## to its end. A start past the end, or nothing left,
  ## is a `problem` naming `record`; the samples are copied, not changed.
  let bad = pilotProblem(r)
  if bad.len > 0: return (@[], bad)
  let who = recordSentence(record) & "'s " & pilotWords(r.aux, r.trace)
  if samples.len == 0: return (@[], who & " has no sample.")
  if not (dtMs > 0 and dtMs < Inf): return (@[], who & " has no sample interval.")
  let lastMs = float64(samples.len - 1) * dtMs
  if r.startMs > lastMs + dtMs / 2:
    return (@[], who & " ends at " & numberText(lastMs) & " ms, so a window from " &
      numberText(r.startMs) & " ms is past its end.")
  let first = pilotStartIndex(r.startMs, dtMs)
  # a length past the trace is the trace's end: clamp before the sample arithmetic
  # a window that ends within one interval of the last sample takes the trace to its end: a rule
  # saved by an earlier version stored the trace's last-sample time (11 999 ms of 12 000
  # samples at 1 ms) as its length, and means the whole trace
  let toEnd = r.spanMs >= float64(samples.len) * dtMs or
    r.startMs + r.spanMs > lastMs - dtMs * (1 - 1e-9)
  let wanted = if toEnd: samples.len - first
               else: samplesInLength(r.spanMs, dtMs)
  let stop = min(first + wanted, samples.len)
  result.samples = newSeq[float32](max(stop - first, 0))
  for i in 0 ..< result.samples.len: result.samples[i] = samples[first + i]
  if result.samples.len == 0:
    result.problem = who & " has no sample from " & numberText(r.startMs) & " ms" &
      (if wanted == 0: " (a length of " & numberText(r.spanMs) & " ms is under one sample of " &
        numberText(dtMs) & " ms)" else: "") & "."

func taperShapeTitle*(shape: TaperShape): string =
  ## The ramp shape as the Generate dialog names it.
  case shape
  of tpLinear: "Linear"
  of tpCosine: "Cosine"
  of tpCos2: "Cosine squared"
  of tpHamming: "Hamming"
  of tpBlackman: "Blackman"
  of tpBlackmanHarris: "Blackman-Harris"
  of tpKaiser: "Kaiser"
  of tpGaussian: "Gaussian"
  of tpPower: "Power"

func taperParamLabel*(shape: TaperShape): string =
  ## The extra field's name for a shape that has a parameter; "" for the rest.
  case shape
  of tpKaiser: "Beta"
  of tpGaussian: "Sigma"
  of tpPower: "Exponent"
  of tpLinear, tpCosine, tpCos2, tpHamming, tpBlackman, tpBlackmanHarris: ""

proc taperDefaultParam*(shape: TaperShape): float64 =
  ## processSEG's default parameter for `shape` (NaN when the shape has none).
  initSweepTaper(0.0, 0.0, shape).param

proc sweepSpec(g: GeneratedReference): SweepSpec =
  ## The processSEG sweep `g` names. Raises `ValueError` as `validate`.
  let amp = if g.amplitude > 0 and g.amplitude < Inf: g.amplitude else: 1.0
  let taper = initSweepTaper(g.taperStartMs, g.taperEndMs, g.taperShape, g.taperParam)
  let phase = g.phaseDeg
  case g.law
  of rlLinear:
    linearSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, taper, startPhaseDeg = phase,
      amplitude = amp)
  of rlExponential:
    exponentialSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, taper, startPhaseDeg = phase,
      amplitude = amp)
  of rlDbPerOctave:
    dbPerOctaveSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, g.boostDb, taper,
      startPhaseDeg = phase, amplitude = amp)
  of rlDbPerHz:
    dbPerHzSweep(g.f1Hz, g.f2Hz, g.durationMs, g.dtMs, g.boostDb, taper,
      startPhaseDeg = phase, amplitude = amp)

proc plainGenerateMessage(msg: string): string =
  ## processSEG's refusal, with its field names as the dialog says them.
  result = msg
  result = result.replace("startPhaseDeg", "the phase")
  result = result.replace("f1Hz", "the start frequency")
  result = result.replace("f2Hz", "the end frequency")
  result = result.replace("lengthMs", "the length")
  result = result.replace("dtMs", "the sample interval")
  result = result.replace("boostDb", "the boost")
  result = result.replace("maxNyquistFraction", "the anti-alias fraction")

proc generateProblem*(g: GeneratedReference): string =
  ## Why `g` cannot be made, in processSEG's words; "" when it can. No
  ## samples are made.
  let tooLong = sweepTooLong(g)
  if tooLong.len > 0: return tooLong
  try:
    let spec = sweepSpec(g)
    filterProblem(g.filter, g.dtMs, spec.sweepLen)
  except CatchableError as e:
    plainGenerateMessage(e.msg)

proc generateSamples*(g: GeneratedReference): seq[float32] {.gcsafe.} =
  ## The sweep `g` names, from processSEG. Raises `ValueError` as that
  ## library does (a frequency past the anti-alias limit, a length that is
  ## not a whole number of samples, tapers that overlap, a parameter or a
  ## phase it refuses). No file is read.
  filteredSamples(sweepSpec(g).sweepSamples(float32), g.dtMs, g.filter)

proc columnEnvelope*(values: openArray[float32]; x0, dx: float64; columns: int):
    tuple[xs, ys: seq[float64]] =
  ## The whole series as a line that keeps every peak. Point `i` is at
  ## `x0 + i·dx`. At most `columns` points: every one of them. More: the
  ## minimum and maximum of each column (`minMaxInto`), in the order they
  ## occur, placed inside the column, and the true samples at the two ends.
  ## A later extreme is not moved to t=0 or t=end. Nothing is skipped.
  ## Empty when there is nothing to draw.
  if values.len == 0 or not (dx > 0 and dx < Inf): return
  let cols = max(columns, 1)
  if values.len <= cols:
    result.xs = newSeq[float64](values.len)
    result.ys = newSeq[float64](values.len)
    for i, v in values:
      result.xs[i] = x0 + float64(i) * dx
      result.ys[i] = float64(v)
    return
  let n = max(1, (values.len + cols - 1) div cols)
  let bins = (values.len + n - 1) div n
  var dst = newSeq[float32](bins * 2)
  minMaxInto(values, n, dst)
  let endX = x0 + float64(values.len - 1) * dx
  result.xs = newSeq[float64](dst.len + 2)
  result.ys = newSeq[float64](dst.len + 2)
  result.xs[0] = x0
  result.ys[0] = float64(values[0])
  for b in 0 ..< bins:
    let i0 = b * n
    let i1 = min(values.len - 1, i0 + n - 1)
    let xA = x0 + float64(i0) * dx
    let span = max(x0 + float64(i1) * dx - xA, dx)
    var a = xA + span * 0.25
    var c = xA + span * 0.75
    if a <= x0: a = x0 + dx * 0.25
    if c >= endX: c = endX - dx * 0.25
    if c <= a: c = a + dx * 0.25
    result.xs[1 + b * 2] = a
    result.xs[2 + b * 2] = c
    result.ys[1 + b * 2] = float64(dst[b * 2])
    result.ys[2 + b * 2] = float64(dst[b * 2 + 1])
  result.xs[^1] = endX
  result.ys[^1] = float64(values[^1])
  for i in 1 ..< result.xs.high:
    if result.xs[i] <= result.xs[i - 1]:
      result.xs[i] = result.xs[i - 1] + dx * 0.01
  if result.xs[^1] <= result.xs[^2]:
    result.xs[^2] = result.xs[^1] - dx * 0.25

type SignalBand* = object
  ## A signal prepared for the pixel columns of a plot (`signalBand`).
  exact*: bool
    ## the true samples (one value each: `lo` equals `hi`), because the range
    ## holds about one sample per column or fewer; else the extremes per column
  xs*: seq[float64] ## each column's first sample time (an exact band: each sample's)
  lo*, hi*: seq[float64] ## each column's smallest and largest sample

proc signalBand*(values: openArray[float32]; x0, dx, xLo, xHi: float64; columns: int):
    SignalBand =
  ## The samples of `values` (sample `i` at `x0 + i·dx`) from `xLo` to `xHi`
  ## (one sample beyond each end, so a line enters the view) for a plot
  ## `columns` pixels wide. At most `columns` samples: every one, `exact`.
  ## More: the smallest and largest sample of each column (`minMaxInto`), so
  ## no sample is skipped, and the last point repeats the final column at the
  ## last sample's time. Empty when there is nothing in range.
  if values.len == 0 or not (dx > 0 and dx < Inf) or xLo.isNaN or xHi.isNaN: return
  let cols = max(columns, 1)
  let first = clamp(int(floor((min(xLo, xHi) - x0) / dx)) - 1, 0, values.high)
  let last = clamp(int(ceil((max(xLo, xHi) - x0) / dx)) + 1, 0, values.high)
  if last < first: return
  let m = last - first + 1
  if m <= cols:
    result.exact = true
    result.xs = newSeq[float64](m)
    result.lo = newSeq[float64](m)
    result.hi = newSeq[float64](m)
    for i in 0 ..< m:
      result.xs[i] = x0 + float64(first + i) * dx
      result.lo[i] = float64(values[first + i])
      result.hi[i] = result.lo[i]
    return
  let step = (m + cols - 1) div cols
  let bins = (m + step - 1) div step
  var dst = newSeq[float32](bins * 2)
  minMaxInto(values.toOpenArray(first, last), step, dst)
  result.xs = newSeq[float64](bins + 1)
  result.lo = newSeq[float64](bins + 1)
  result.hi = newSeq[float64](bins + 1)
  for b in 0 ..< bins:
    result.xs[b] = x0 + float64(first + b * step) * dx
    result.lo[b] = float64(min(dst[b * 2], dst[b * 2 + 1]))
    result.hi[b] = float64(max(dst[b * 2], dst[b * 2 + 1]))
  result.xs[bins] = x0 + float64(last) * dx
  result.lo[bins] = result.lo[bins - 1]
  result.hi[bins] = result.hi[bins - 1]

func spectrumAxis*(f1, f2, nyquist: float64): tuple[lo, hi: float64] =
  ## The spectrum plot's frequency axis for a sweep from `f1` to `f2`: the
  ## band plus a quarter of it on each side, held within 0 .. Nyquist. A
  ## band of no width is a short span about that frequency, so the axis is
  ## not a point. A Nyquist that is not a positive number is not a clamp.
  if f1.isNaN or f2.isNaN:
    return (lo: 0.0, hi: (if nyquist > 0 and nyquist < Inf: nyquist else: 1.0))
  let loF = min(f1, f2)
  let hiF = max(f1, f2)
  let band = hiF - loF
  let margin = 0.25 * band
  result.lo = loF - margin
  result.hi = hiF + margin
  if result.lo < 0: result.lo = 0
  if nyquist > 0 and nyquist < Inf:
    if result.lo > nyquist: result.lo = nyquist
    if result.hi > nyquist: result.hi = nyquist
  if result.hi <= result.lo:
    let pad = max(band, 1.0)
    result.lo = max(0.0, loF - pad)
    result.hi = loF + pad
    if nyquist > 0 and nyquist < Inf and result.hi > nyquist: result.hi = nyquist
    if result.hi <= result.lo: result.hi = result.lo + 1

func spectrumFitKey*(gen: int; f1, f2, nyquist: float64): string =
  ## Changes when the frequencies change, so the spectrum plot fits again.
  let axis = spectrumAxis(f1, f2, nyquist)
  "s" & $gen & " " & $axis.lo & " " & $axis.hi

proc previewSpectrum*(samples: openArray[float32]; dtMs: float64):
    tuple[hz, db: seq[float64]] {.gcsafe.} =
  ## The amplitude spectrum of `samples` in dB, peak at 0, from the same
  ## processSEG call a stored reference's window uses (`amplitudeOf`), then
  ## `toDbInto`. Empty when there is nothing to transform.
  let spec = amplitudeOf(samples, dtMs)
  result.hz = spec.hz
  result.db = newSeq[float64](spec.amp.len)
  if spec.amp.len > 0:
    toDbInto(spec.amp, result.db)

proc buildGeneratePreview*(g: GeneratedReference): tuple[samples: seq[float32];
    hz, db: seq[float64]; problem: string; delay: float64] {.gcsafe.} =
  ## The whole sweep `g` names (through its recording filter and shift) and its
  ## amplitude spectrum in dB, or processSEG's reason it cannot be made (then no
  ## samples). `delay` is the filter's bulk delay over the sweep's band in samples
  ## (NaN: no filter), a suggestion for the dialog.
  result.samples = @[]
  result.hz = @[]
  result.db = @[]
  result.delay = NaN
  result.problem = generateProblem(g)
  if result.problem.len > 0: return
  result.samples = generateSamples(g)
  result.delay = suggestedDelay(g.filter, g.dtMs, g.f1Hz, g.f2Hz)
  let spec = previewSpectrum(result.samples, g.dtMs)
  result.hz = spec.hz
  result.db = spec.db

# ----------------------------------------------------------------- document --

proc nowText(): string =
  now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc newId(index: ReferenceIndex; folder = ""): string =
  ## A new entry id. With `folder`, an id whose SEG-Y file is already there is passed
  ## over too (a new index beside the files of the one it replaced).
  let base = "r" & $getTime().toUnix
  var n = index.entries.len + 1
  result = base & "-" & $n
  while index.findId(result) >= 0 or
      (folder.len > 0 and fs.fileExists(folder / result & ".sgy")):
    inc n
    result = base & "-" & $n

proc value(w: var NifWriter; tag, s: string) =
  w.open tag
  w.add s
  w.close

proc value(w: var NifWriter; tag: string; x: float64) =
  w.open tag
  w.add x
  w.close

proc value(w: var NifWriter; tag: string; i: int64) =
  w.open tag
  w.add i
  w.close

proc value(w: var NifWriter; tag: string; i: int) =
  w.open tag
  w.add int64(i)
  w.close

proc value(w: var NifWriter; tag: string; b: bool) =
  w.open tag
  w.add b
  w.close

proc writeFilter(w: var NifWriter; f: RefFilter) =
  ## Only a filter that is on: an older program ignores the unknown `filter`.
  if f.kind == rfNone: return
  w.open "filter"
  w.value("kind", $f.kind)
  w.value("taps", f.taps)
  w.value("highCutHz", f.highCutHz)
  w.value("highSlopeDb", f.highSlopeDb)
  w.value("lowCutHz", f.lowCutHz)
  w.value("lowSlopeDb", f.lowSlopeDb)
  if f.coefficients.len > 0: w.value("coefficients", coefficientsText(f.coefficients))
  w.value("family", $f.family)
  w.value("highOrder", f.highOrder)
  w.value("lowOrder", f.lowOrder)
  w.value("rippleDb", f.rippleDb)
  w.value("shiftSamples", f.shiftSamples)
  w.value("shiftTyped", f.shiftTyped)
  w.close

proc writeOrigin(w: var NifWriter; o: ReferenceOrigin) =
  w.open "source"
  w.value("generated", o.generated)
  if o.generated:
    w.value("law", $o.law)
    w.value("f1Hz", o.f1Hz)
    w.value("f2Hz", o.f2Hz)
    w.value("durationMs", o.durationMs)
    w.value("dtMs", o.dtMs)
    w.value("taperStartMs", o.taperStartMs)
    w.value("taperEndMs", o.taperEndMs)
    w.value("taperShape", $o.taperShape)
    if not o.taperParam.isNaN: w.value("taperParam", o.taperParam)
    w.value("phaseDeg", o.phaseDeg)
    w.value("amplitude", o.amplitude)
    w.value("boostDb", o.boostDb)
    w.writeFilter o.filter
  elif o.pilot:
    w.value("pilot", true)
    w.value("pilotAux", o.pilotAux)
    w.value("trace", o.trace)
    w.value("fromMs", o.fromMs)
    w.value("spanMs", o.spanMs)
    if o.pilotPhaseDeg != 0: w.value("phaseDeg", o.pilotPhaseDeg)
  else:
    w.value("fileName", o.fileName)
    if not o.record.isNaN: w.value("record", o.record)
    w.value("trace", o.trace)
    w.value("fromMs", o.fromMs)
    w.value("toMs", o.toMs)
  w.close

proc writeEntry(w: var NifWriter; e: ReferenceEntry) =
  w.open "entry"
  w.value("id", e.id)
  w.value("name", e.name)
  w.value("intervalUs", e.intervalUs)
  w.value("samples", e.samples)
  w.value("date", e.date)
  w.value("file", e.file)
  w.writeOrigin e.origin
  for n in e.later: w.add n
  w.close

proc indexDocument(index: ReferenceIndex): string =
  var w = initNifWriter()
  w.open "references"
  w.value("version", int64(ReferenceVersion))
  for e in index.entries: w.writeEntry e
  for n in index.later: w.add n
  w.close
  w.finish

proc kidString(n: NifNode): string =
  if n.kids.len >= 1 and n.kids[0].kind == nkString: n.kids[0].text else: ""

proc kidNumber(n: NifNode): float64 =
  if n.kids.len >= 1:
    case n.kids[0].kind
    of nkFloat: n.kids[0].floatVal
    of nkInt: float64(n.kids[0].intVal)
    else: NaN
  else: NaN

proc kidInt(n: NifNode): int =
  if n.kids.len >= 1 and n.kids[0].kind == nkInt: int(n.kids[0].intVal) else: 0

proc kidBool(n: NifNode): bool =
  n.kids.len >= 1 and n.kids[0].kind == nkIdent and n.kids[0].text == "true"

proc readFilter(n: NifNode; problems: var seq[string]): RefFilter =
  ## A filter an older archive does not have, or one this version cannot read,
  ## is none.
  for c in n.kids:
    if c.kind != nkTree: continue
    case c.tag
    of "kind":
      let s = kidString(c)
      var found = false
      for v in RefFilterKind:
        if $v == s:
          result.kind = v
          found = true
      if not found and s.len > 0:
        problems.add "a recording filter \"" & s & "\" is not one this version makes: kept as none"
    of "taps": result.taps = kidInt(c)
    of "highCutHz": result.highCutHz = kidNumber(c)
    of "highSlopeDb": result.highSlopeDb = kidNumber(c)
    of "lowCutHz": result.lowCutHz = kidNumber(c)
    of "lowSlopeDb": result.lowSlopeDb = kidNumber(c)
    of "coefficients":
      let t = parseCoefficients(kidString(c))
      if t.problem.len == 0: result.coefficients = t.taps
      else: problems.add "the recording filter's coefficients: " & t.problem
    of "family":
      let s = kidString(c)
      for v in RefFilterFamily:
        if $v == s: result.family = v
    of "highOrder": result.highOrder = kidInt(c)
    of "lowOrder": result.lowOrder = kidInt(c)
    of "rippleDb": result.rippleDb = kidNumber(c)
    of "shiftSamples": result.shiftSamples = kidInt(c)
    of "shiftTyped": result.shiftTyped = kidBool(c)
    else: discard
  for x in [addr result.highCutHz, addr result.highSlopeDb, addr result.lowCutHz,
      addr result.lowSlopeDb, addr result.rippleDb]:
    if x[].isNaN: x[] = 0

proc readOrigin(n: NifNode; problems: var seq[string]): ReferenceOrigin =
  var generated = false
  var law = rlLinear
  var shape = tpCos2
  var f1, f2, durationMs, dt, t0, t1, amp, boost, record, fromMs, toMs, param = NaN
  var phase = 0.0
  var fileName = ""
  var trace = 0
  var pilot, pilotAux = false
  var spanMs = NaN
  var filter = RefFilter()
  var sawGenerated = false
  for c in n.kids:
    if c.kind != nkTree: continue
    case c.tag
    of "generated":
      generated = kidBool(c)
      sawGenerated = true
    of "law":
      let s = kidString(c)
      var found = false
      for v in ReferenceLaw:
        if $v == s:
          law = v
          found = true
      if not found and s.len > 0:
        problems.add "a sweep type \"" & s & "\" is not one this version makes: kept as linear"
    of "f1Hz": f1 = kidNumber(c)
    of "f2Hz": f2 = kidNumber(c)
    of "durationMs": durationMs = kidNumber(c)
    of "dtMs": dt = kidNumber(c)
    of "taperStartMs": t0 = kidNumber(c)
    of "taperEndMs": t1 = kidNumber(c)
    of "taperShape":
      let s = kidString(c)
      var found = false
      for v in TaperShape:
        if $v == s:
          shape = v
          found = true
      if not found and s.len > 0:
        problems.add "a taper shape \"" & s &
          "\" is not one this version makes: kept as cosine squared"
    of "taperParam": param = kidNumber(c)
    of "phaseDeg":
      let p = kidNumber(c)
      if p == p: phase = p
    of "amplitude": amp = kidNumber(c)
    of "boostDb": boost = kidNumber(c)
    of "fileName": fileName = kidString(c)
    of "record": record = kidNumber(c)
    of "trace": trace = kidInt(c)
    of "fromMs": fromMs = kidNumber(c)
    of "toMs": toMs = kidNumber(c)
    of "pilot": pilot = kidBool(c)
    of "pilotAux": pilotAux = kidBool(c)
    of "spanMs": spanMs = kidNumber(c)
    of "filter": filter = readFilter(c, problems)
    else: discard
  if not sawGenerated: generated = f1 == f1 # a frequency was given
  if generated:
    ReferenceOrigin(generated: true, law: law, f1Hz: f1, f2Hz: f2, durationMs: durationMs,
      dtMs: dt, taperStartMs: t0, taperEndMs: t1, taperShape: shape, taperParam: param,
      phaseDeg: phase, filter: filter,
      amplitude: (if amp == amp: amp else: 1.0), boostDb: (if boost == boost: boost else: 0.0))
  else:
    ReferenceOrigin(generated: false, fileName: fileName, record: record, trace: trace,
      fromMs: (if fromMs == fromMs: fromMs else: 0.0), toMs: toMs, pilot: pilot,
      pilotAux: pilotAux, spanMs: (if spanMs == spanMs: spanMs else: 0.0),
      pilotPhaseDeg: (if pilot and phase == 180: 180.0 else: 0.0))

proc readEntry(n: NifNode; problems: var seq[string]): ReferenceEntry =
  for c in n.kids:
    if c.kind != nkTree:
      continue
    case c.tag
    of "id": result.id = kidString(c)
    of "name": result.name = kidString(c)
    of "intervalUs": result.intervalUs = kidNumber(c)
    of "samples": result.samples = kidInt(c)
    of "date": result.date = kidString(c)
    of "file": result.file = kidString(c)
    of "source": result.origin = readOrigin(c, problems)
    else: result.later.add c
  if result.id.len == 0 or result.name.len == 0:
    problems.add "an entry with no id or no name was left out"

proc readIndexDoc(text, name: string): ReferenceIndex =
  var doc: seq[NifNode]
  try:
    doc = parseNif(text, name)
  except NifError as e:
    return ReferenceIndex(damaged: true, problems: @[e.msg])
  var root = -1
  for i, n in doc:
    if n.kind == nkTree and n.tag.startsWith("."): discard
    elif root < 0 and n.isTree("references"): root = i
  if root < 0:
    return ReferenceIndex(damaged: true,
      problems: @[name & " holds no reference index"])
  result.version = ReferenceVersion
  for c in doc[root].kids:
    if c.kind != nkTree: continue
    case c.tag
    of "version":
      result.version = kidInt(c)
    of "entry":
      var problems: seq[string]
      let e = readEntry(c, problems)
      result.problems.add problems
      if e.id.len > 0 and e.name.len > 0: result.entries.add e
    else: result.later.add c
  if result.version > ReferenceVersion:
    result.newer = true
    result.problems.add name & " was written by a newer viewSEG (version " &
      $result.version & "): it is not changed"

proc markMissing(folder: string; index: var ReferenceIndex) =
  for e in index.entries.mitems:
    if e.isPilot:
      e.missing = false # a rule: it has no file
    elif not singleFileName(e.file):
      e.blocked = true
      e.missing = true
      index.problems.add "an entry's file \"" & e.file &
        "\" is not a file name in the archive: it was left"
    else:
      e.missing = not fs.fileExists(folder / e.file)

proc noteOrphans(folder: string; index: var ReferenceIndex) =
  ## SEG-Y files in the folder with no index entry, left where they are.
  if not fs.dirExists(folder): return
  var known: seq[string] = @[]
  for e in index.entries:
    if singleFileName(e.file): known.add e.file
  var n = 0
  try:
    for kind, path in fs.walkDir(folder):
      if kind == pcFile and path.extractFilename.endsWith(".sgy") and
          path.extractFilename notin known:
        inc n
  except OSError:
    return
  if n > 0:
    index.problems.add ($n & (if n == 1: " reference file is" else: " reference files are") &
      " not in the index")

proc indexText(path: string): string =
  ## The text of the index file at `path`. Raises `IOError` naming the file
  ## when it is there but cannot be read (permissions, a failing drive).
  try:
    result = fs.readFile(path)
  except IOError as e:
    raise newException(IOError, path & " cannot be read: " & e.msg)

proc readIndex(folder: string): ReferenceIndex =
  ## `loadIndex`, but an index file that cannot be read raises `IOError`.
  let path = indexPath(folder)
  if not fs.fileExists(path): return ReferenceIndex(version: ReferenceVersion)
  result = readIndexDoc(indexText(path), path)
  markMissing(folder, result)
  noteOrphans(folder, result)

proc loadIndex*(folder: string): ReferenceIndex {.gcsafe.} =
  ## The archive in `folder`. A missing folder is an empty archive. A
  ## document that is not one is `damaged` (the file is left as it was) and
  ## its problem is said; an entry that cannot be used is left out and said.
  ## A SEG-Y file that is not there marks its entry `missing`. An index file
  ## that cannot be read is an empty archive whose problem says why.
  assertWorkerThread()
  try:
    result = readIndex(folder)
  except IOError as e:
    result = ReferenceIndex(problems: @[e.msg])

proc writeAtomic(path, text: string) =
  ## `text` written to `path`: a temporary file beside it, flushed, then
  ## renamed over it. A reader sees the old file or the new one.
  fs.writeTextAtomic(path, text)

proc putAsideBack(folder: string): string =
  ## Moves `index.nif.damaged` back to `index.nif`. "" when the index is back.
  ## Otherwise names what is left and where.
  let path = indexPath(folder)
  let aside = path & ".damaged"
  if not fs.fileExists(aside):
    if fs.fileExists(path): return ""
    return aside & " is not there and " & path & " is missing"
  if fs.fileExists(path):
    return aside & " was left beside " & path
  try:
    fs.moveFile(aside, path)
    ""
  except CatchableError as e:
    aside & " was left (" & path & " was not put back: " & e.msg & ")"

proc writeIndex*(folder: string; index: ReferenceIndex) {.gcsafe.} =
  ## Writes `index` atomically. A damaged file already there (read, but not
  ## an index) is moved aside (`index.nif.damaged`, replacing an older one)
  ## once the new index is written beside it, so a write does not destroy it.
  ## A newer version's file is left alone (`ValueError`), and so is one that
  ## cannot be read (`IOError`): nothing is written. When the write fails, the
  ## folder is as it was, the damaged file and an older `index.nif.damaged`
  ## included; only when the new index cannot be renamed into place after the
  ## damaged file was moved aside is the older one gone (the damaged file is
  ## moved back), and if that move back fails too the `IOError` names what is
  ## left and where.
  assertWorkerThread()
  if index.newer:
    raise newException(ValueError, "the reference index was written by a newer viewSEG: " &
      "it is not changed")
  fs.createDir(folder)
  let path = indexPath(folder)
  var damaged = false
  if fs.fileExists(path):
    let prior = readIndexDoc(indexText(path), path)
    if prior.newer:
      raise newException(ValueError, "the reference index was written by a newer viewSEG: " &
        "it is not changed")
    damaged = prior.damaged
  if not damaged:
    writeAtomic(path, indexDocument(index))
    return
  # the new index is on the disk before the damaged one is moved: a full disk
  # fails here, with nothing in the folder changed
  let tmp = fs.writeTextTemporary(path, indexDocument(index))
  try:
    fs.moveFile(path, path & ".damaged")
  except CatchableError as e:
    discard fs.tryRemoveFile(tmp)
    raise newException(IOError, path & " could not be set aside as " &
      ReferenceIndexName & ".damaged: " & e.msg)
  try:
    fs.moveFile(tmp, path)
  except CatchableError as e:
    discard fs.tryRemoveFile(tmp)
    var msg = "cannot write " & path & ": " & e.msg
    let back = putAsideBack(folder)
    if back.len > 0: msg.add "; " & back
    raise newException(IOError, msg)

proc writeReferenceFile*(path, name: string; intervalUs: float64; samples: openArray[float32];
    origin: ReferenceOrigin) {.gcsafe.} =
  ## One-trace IEEE-float SEG-Y at `path`: the name in the textual header,
  ## the sample interval in the trace header, a sweep's trace code. The
  ## writer's own close renames its temporary file over `path`.
  assertWorkerThread()
  var lines = @["viewSEG reference: " & name]
  if origin.generated:
    lines.add "generated " & lawTitle(origin.law) & " " & numberText(origin.f1Hz) & "-" &
      numberText(origin.f2Hz) & " Hz, " & numberText(origin.durationMs) & " ms, " &
      numberText(origin.dtMs) & " ms, " & taperShapeTitle(origin.taperShape) &
      " taper, phase " & numberText(origin.phaseDeg) & " deg"
  elif origin.fileName.len > 0:
    lines.add "stored from " & origin.fileName & ", trace " & $origin.trace &
      ", " & numberText(origin.fromMs) & " to " & numberText(origin.toMs) & " ms"
    if intervalUs > 0:
      lines.add "length " & lengthWords(samples.len, intervalUs / 1000)
  var problems: seq[string] = @[]
  fs.refuseDbFile(path)
  {.cast(gcsafe).}:
    var w = openSeismicWriter(path, SegyOutputOptions(text: lines))
    var k = initTraceKeys()
    (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, 1.0, 0.0, intervalUs)
    (k.traceCode, k.status) = (6'i16, tsAuxiliary)
    w.writeTrace(k, samples)
    let said = w.close()
    for d in said: problems.add d.msg
  if problems.len > 0:
    raise newException(IOError, problems.join("; "))

proc copyRow[T](samples: T; row: int): seq[float32] =
  result = newSeq[float32](samples.shape[1])
  for i in 0 ..< result.len:
    result[i] = float32(samples[row, i])
    if not (abs(result[i]) < Inf): result[i] = 0

proc readReferenceFile*(path: string): tuple[samples: seq[float32];
    intervalUs: float64] {.gcsafe.} =
  ## The one trace of a reference's SEG-Y, and its sample interval. Raises
  ## `IOError` when the file cannot be read, and `ValueError` when it holds
  ## no trace.
  assertWorkerThread()
  if not fs.fileExists(path):
    raise newException(IOError, "the reference file is missing")
  fs.refuseDbFile(path)
  var rows: seq[float32] = @[]
  var us = 0.0
  {.cast(gcsafe).}:
    var f = openSeismic(path, keys = true)
    if f.len < 1:
      f.close()
      raise newException(ValueError, "the reference file has no trace")
    us = f.sampleIntervalUs(0)
    fs.mappedRead(path)
    rows = copyRow(f.readTraces(0 .. 0), 0)
    f.close()
  clearCycleRoots()
  (rows, us)

proc readRawTrace*(file: ptr SeismicFile; path: string; trace: int): seq[float32] {.gcsafe.} =
  ## Trace `trace` of an open file, decoded, with no filter, gain or
  ## polarity. A sample that is not a number becomes 0, as the plot draws
  ## one. Empty when the trace cannot be decoded. Raises `IOError` in plain
  ## words when parseSEG's guard found the file cut short or a read failed.
  assertWorkerThread()
  if not file[].inMemory: fs.mappedRead(path)
  {.cast(gcsafe).}:
    let why = cutWhy(file[])
    if why.len > 0: raise newException(IOError, why)
    result = copyRow(file[].readTraces(trace .. trace), 0)
  clearCycleRoots()

proc addEntry(index: var ReferenceIndex; name: string; intervalUs: float64;
    samples: openArray[float32]; origin: ReferenceOrigin; folder = ""): ReferenceEntry =
  ## An entry for samples about to be written. Raises `ValueError` for a
  ## name already used or empty. Does not write. With `folder`, its id names
  ## no file already there.
  let problem = index.nameProblem(name)
  if problem.len > 0: raise newException(ValueError, problem)
  let id = newId(index, folder)
  result = ReferenceEntry(id: id, name: name.strip, intervalUs: intervalUs,
    samples: samples.len, origin: origin, date: nowText(), file: id & ".sgy")

proc holdArchive(folder: string): FileLock {.gcsafe.} =
  ## The lock the other per-user documents use, so two writers of this
  ## archive do not drop each other's entry. The index is read again under it.
  let path = archiveLockPath(folder)
  try:
    fs.createDir(path.parentDir)
  except IOError, OSError:
    discard
  fs.lockFile(path, initDuration(seconds = 2))

proc readForChange(folder: string): ReferenceIndex {.gcsafe.} =
  ## The index, read again while the archive lock is held. An index file
  ## that is there but cannot be read raises `IOError` ("... index.nif cannot
  ## be read: <why>"), before anything in the folder is changed.
  readIndex(folder)

proc readForStore(folder: string; repair: IndexRepair; fresh: var bool): ReferenceIndex =
  ## `readForChange` for a store asked with `repair`. An index file that cannot
  ## be read or is damaged raises `BrokenIndexError` with `irAsk`; with
  ## `irOverwrite` it gives a new, empty index and sets `fresh`.
  fresh = false
  var broken = ""
  try:
    result = readForChange(folder)
    if result.damaged and repair != irNone: broken = result.problems[0]
  except IOError as e:
    if repair == irNone: raise
    broken = e.msg
  if broken.len > 0:
    if repair == irAsk: raise newException(BrokenIndexError, broken)
    fresh = true
    result = ReferenceIndex(version: ReferenceVersion)

proc undoStore(folder, written: string; fresh: bool): string =
  ## After the index of a store could not be written: remove the new SEG-Y and,
  ## for a `fresh` index, put the old index back. "" when that is done: the
  ## folder is as it was, except that an older `index.nif.damaged`, replaced
  ## by a fresh index's move aside, is not brought back. Otherwise what is
  ## left and where.
  result = ""
  let sgy = folder / written
  if not fs.tryRemoveFile(sgy):
    result = sgy & " was left"
  if fresh:
    let back = putAsideBack(folder)
    if back.len > 0:
      if result.len > 0: result.add "; "
      result.add back

proc setAside(folder, written: string) =
  ## Moves the index file aside as `index.nif.damaged` (over an older one).
  ## When that fails, the reference file `written` is removed again and
  ## `IOError` says why: the folder is as it was. When that removal fails
  ## too, the message names the SEG-Y left behind and where.
  let path = indexPath(folder)
  try:
    fs.moveFile(path, path & ".damaged")
  except CatchableError as e:
    var msg = path & " could not be set aside as " &
      ReferenceIndexName & ".damaged: " & e.msg
    let sgy = folder / written
    if not fs.tryRemoveFile(sgy):
      msg.add "; " & sgy & " was left"
    raise newException(IOError, msg)

proc storeSamples*(folder, name: string; intervalUs: float64; samples: openArray[float32];
    origin: ReferenceOrigin; repair = irNone): string {.gcsafe.} =
  ## Writes a reference and returns its id. A name already used raises
  ## `ValueError` and writes nothing. The SEG-Y is written first, then the
  ## index, so a failure leaves no index entry for a file that is not there.
  ## The index is read again under the per-user lock, so another writer of
  ## this archive is not dropped. An index file that cannot be read, or is
  ## damaged, is handled as `repair` says (`IndexRepair`): refused, writing
  ## nothing, or, with `irOverwrite`, moved aside and replaced by a new index
  ## holding this reference alone (the files of the old one are left). When
  ## the new index cannot be written, the new SEG-Y is removed and the index
  ## is left as it was (`writeIndex`); after `irOverwrite`'s move aside the
  ## old index is put back (an older `index.nif.damaged`, replaced by that
  ## move aside, is not brought back). If any of those fails too, the
  ## `IOError` names what is left and where.
  assertWorkerThread()
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var fresh = false
  var index = readForStore(folder, repair, fresh)
  if index.newer:
    raise newException(ValueError, index.problems.join("; "))
  # A damaged index is moved aside by the save; what could be read is kept.
  index.damaged = false
  let e = addEntry(index, name, intervalUs, samples, origin, if fresh: folder else: "")
  fs.createDir(folder)
  writeReferenceFile(folder / e.file, e.name, intervalUs, samples, origin)
  index.entries.add e
  if fresh: setAside(folder, e.file)
  try:
    writeIndex(folder, index)
  except CatchableError as err:
    let left = undoStore(folder, e.file, fresh)
    if left.len > 0:
      raise newException(IOError, err.msg & "; " & left)
    raise
  e.id

proc storePilotRule*(folder: string; r: PilotRule): string {.gcsafe.} =
  ## Stores the rule `r` names (no samples, no file) and returns its id. A
  ## name already used, or a rule that names no pilot, raises `ValueError`
  ## and writes nothing; an index file that cannot be read raises `IOError`
  ## and writes nothing. A damaged one is moved aside by the index write, and
  ## left as it was when that write fails (`writeIndex`).
  assertWorkerThread()
  let bad = pilotProblem(r)
  if bad.len > 0: raise newException(ValueError, bad)
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var index = readForChange(folder)
  if index.newer:
    raise newException(ValueError, index.problems.join("; "))
  index.damaged = false
  let name = if not r.name.isEmptyOrWhitespace: r.name.strip else: defaultPilotName(r)
  let problem = index.nameProblem(name)
  if problem.len > 0: raise newException(ValueError, problem)
  let id = newId(index)
  index.entries.add ReferenceEntry(id: id, name: name, date: nowText(),
    origin: ReferenceOrigin(generated: false, pilot: true, pilotAux: r.aux, trace: r.trace,
    fromMs: r.startMs, spanMs: r.spanMs, pilotPhaseDeg: r.phaseDeg, record: NaN,
    toMs: -1)) # a rule has no interval: no last sample
  fs.createDir(folder)
  writeIndex(folder, index)
  id

proc refuseBlocked(e: ReferenceEntry; what: string) =
  if e.blocked:
    raise newException(ValueError, "the reference \"" & e.name &
      "\" names a file outside the archive: it was not " & what)

proc renameIn*(folder, id, name: string) {.gcsafe.} =
  ## Renames the reference `id`. A name already used, or no such reference,
  ## raises `ValueError`. The SEG-Y is written again so its textual header
  ## carries the new name. An entry whose file is not a name in the folder
  ## is left alone. An index file that cannot be read raises `IOError` and
  ## changes nothing.
  assertWorkerThread()
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var index = readForChange(folder)
  if index.damaged or index.newer:
    raise newException(ValueError, index.problems.join("; "))
  let i = index.findId(id)
  if i < 0: raise newException(ValueError, "there is no reference \"" & id & "\"")
  refuseBlocked(index.entries[i], "renamed")
  let problem = index.nameProblem(name)
  if problem.len > 0 and index.findName(name.strip) != i:
    raise newException(ValueError, problem)
  if index.entries[i].isPilot:
    index.entries[i].name = name.strip
    writeIndex(folder, index)
    return
  if index.entries[i].missing:
    raise newException(ValueError, "the reference \"" & index.entries[i].name &
      "\" has no file: it cannot be renamed")
  let path = folder / index.entries[i].file
  let (samples, us) = readReferenceFile(path)
  index.entries[i].name = name.strip
  writeReferenceFile(path, name.strip, us, samples, index.entries[i].origin)
  writeIndex(folder, index)

proc deleteIn*(folder, id: string): string {.gcsafe.} =
  ## Removes the reference `id` and its SEG-Y. Returns its name. No such
  ## reference raises `ValueError`. An entry whose file is not a name in
  ## the folder is left alone, file and all. An index file that cannot be
  ## read raises `IOError` and changes nothing.
  assertWorkerThread()
  var lock = holdArchive(folder)
  defer: fs.unlock(lock)
  var index = readForChange(folder)
  if index.damaged or index.newer:
    raise newException(ValueError, index.problems.join("; "))
  let i = index.findId(id)
  if i < 0: raise newException(ValueError, "there is no reference \"" & id & "\"")
  refuseBlocked(index.entries[i], "deleted")
  result = index.entries[i].name
  if singleFileName(index.entries[i].file):
    discard fs.tryRemoveFile(folder / index.entries[i].file)
  index.entries.delete i
  writeIndex(folder, index)

proc copyInto*(fromFolder, toFolder, id: string): string {.gcsafe.} =
  ## Copies reference `id` from one archive into the other (a new id, the
  ## same name and samples). Returns the new id. A name already in the
  ## destination raises `ValueError` and copies nothing, and so does a
  ## destination index file that cannot be read (`IOError`). A failed write
  ## of the destination's index leaves it as it was, with no new SEG-Y
  ## (`storeSamples`).
  assertWorkerThread()
  let src = loadIndex(fromFolder)
  let i = src.findId(id)
  if i < 0:
    raise newException(ValueError, "there is no reference \"" & id & "\" in the main archive")
  if src.entries[i].isPilot:
    return storePilotRule(toFolder, pilotRuleOf(src.entries[i]))
  if src.entries[i].blocked:
    raise newException(ValueError, "the reference \"" & src.entries[i].name &
      "\" names a file outside the archive: it was not copied")
  if src.entries[i].missing:
    raise newException(ValueError, "the reference \"" & src.entries[i].name &
      "\" has no file: it was not copied")
  if not singleFileName(src.entries[i].file):
    raise newException(ValueError, "the reference \"" & src.entries[i].name &
      "\" names a file outside the archive: it was not copied")
  let (samples, us) = readReferenceFile(fromFolder / src.entries[i].file)
  storeSamples(toFolder, src.entries[i].name, us, samples, src.entries[i].origin)
