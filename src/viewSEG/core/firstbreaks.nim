## The first-break overlay's data: for each trace of a record, the time of
## the first break as picked (processSEG's `qc/firstbreak`) and the time a
## refraction model fitted to the confident picks expects it at the trace's
## source-receiver offset (processSEG's `qc/shotfit`, `ShotFit.modelMs`).
## Both are in ms on the record's time axis, NaN where unknown; the lists
## are indexed by the trace's place in the file less `first`, so they hold
## whatever order the plot shows the traces in.
##
## The job that makes them is `core/firstbreakjobs`. Nothing here reads a
## file or draws: the view maps these times to the plot's traces (file time,
## plus a trace's edit shift where the pick is drawn) and the cursor readout
## (`readoutText`) tells the pick in display time and the model in file time.
##
## - A trace with no pick has only the model time; a trace the model cannot
##   place (no offset, or too few confident picks to fit) only the pick.
## - The offsets are surveyed distances in a length unit (`bsSurvey`),
##   else the headers' own, or derived from the
##   file's own coordinates (`bsFile`); with neither (`bsNone`) there is no
##   model and `modelNote` says what is missing.
## - What the model is, in words (`modelWords`, for the key's tooltip) and as
##   numbers (`velocityUnit`, `segments`): a refraction fit to the record's own
##   picks, its velocity or velocities in the offsets' unit per second.
## - Each trace's signal-to-noise ratio about the default fit (`snrDb`, `snrOf`), or why it has
##   none (`snrWhy`), and the record's median (`snr`): `core/snrwindows`. The readout ends with
##   them.

import std/[math, strutils, tables]
import parseSEG
import processSEG/qc/[firstbreak, shotfit]
import breakmodel, breakrule, components, edits, jobs, join, mapkinds, processing, session,
  snrwindows

export breakrule, snrwindows

const
  FirstPassWindowMs* = 20.0 ## the first pass's window: the picker's default
  GatherShotNote* = "A receiver gather's traces are each from another shot: shot statics " &
    "(each shot's time zero, hole depth and uphole) are not removed, and the traces beside " &
    "a trace are the adjacent shots along its source line."
  GatherFilterWhy* = "not for a receiver gather: its traces are shots at different places, " &
    "which the map's filters do not mark (the first-break overlay on the plot flags them)"

type
  BreakSource* = enum
    ## Where the offsets the model used came from.
    bsNone = "none"     ## no trace has an offset
    bsSurvey = "survey" ## the imported survey's (a join derived them)
    bsFile = "file"     ## the file's own headers, or its own coordinates

  BreakState* = enum
    bkComputing, bkDone, bkFailed

  SkipReason* = enum
    ## Why the picker left a trace of the record out (it has no pick, and no bars).
    srNone = ""                          ## it was picked (a pick may still be none)
    srKilled = "killed"                  ## the trace is killed
    srInterval = "other sample interval" ## its interval is not the record's
    srUnreadable = "unreadable"          ## its samples could not be decoded or read
    srUnit = "offset in another unit"
      ## an offset in angles or a receiver gather's offset in another unit that could
      ## not be converted

  GuideState* = enum
    ## Whether the picks shown were guided by the model shown (`shownBreaks` in the state
    ## shows another model's picks while those of the one asked for are made, or could not be).
    gdOwn ## guided by the model shown (or by the record's fit, when it is fitted)
    gdMaking ## guided by another model; the picks guided by this one are being made
    gdFailed ## guided by another model; picking for this one failed or was stopped

  BreakKey* = tuple[file: SessionId; gather, keys: int; killed: seq[int]; off: seq[uint8];
      guide: BreakModel; pick: PickBasis]
    ## What a result is of: the record, the file's keys as they were read
    ## (a join or a header edit changes them), the traces killed in it, the
    ## components the panel's filter switches off (which traces a node
    ## record's model is fitted from, `fitMask`), and the given model that
    ## guides the second pass of picking (`BreakModel()` when none is given).

  FirstBreaks* = object
    ## One record's first breaks, as its job found them.
    job*: JobId = NoJob       ## the job making it; `NoJob` once it has ended
    key*: BreakKey
    state*: BreakState
    first*: int               ## the file's trace number of the record's first trace
    pickMs*: seq[float64]     ## per trace of the record; NaN for no pick
    earlierMs*: Table[int, float64]
      ## Onsets before the displayed picks that the record's line left doubtful, in file-time
      ## ms, keyed by record index.
    otherMs*, firstOtherMs*: Table[int, float64]
      ## For a pick with two times that the record's line settled, the time not taken: of the
      ## displayed picks, and of the first pass's (`geometry.firstMs`). File-time ms, keyed by
      ## record index.
    modelMs*: seq[float64] ## per trace of the record; NaN where the model gives none
    confidence*: seq[float64] ## of each pick, 0 .. 1
    skipped*: seq[SkipReason]
      ## per trace of the record: why the picker left it out, as the job saw it; empty when
      ## none was (`srNone` for a trace it picked or looked at)
    shiftMs*: seq[float64]
      ## Per trace, what to add to its file times to use the picker's origin.
    originMs*: float64
      ## Start in ms of the record's first seismic trace with a usable interval, or 0
      ## when that start is unknown. The picker uses it as the origin for `shiftMs`.
    flagged*: seq[bool]
      ## per trace: off the model or off its neighbours (`rule`: `core/breakrule`)
    dtMs*: float64 ## the record's sample interval
    source*: BreakSource
    withOffset*: int ## traces of the record that have an offset
    fromPositions*: int
      ## of them, those whose offset is the distance between the survey's positions (a join set
      ## both ends); the others' are the headers' or derived from the file's coordinates
    headerDiffers*: bool
      ## an offset from the survey's positions differs from the header offset the keys hold
    used*: int ## the confident picks the model was fitted to
    modelled*: int ## traces the model gives a time for
    picked*: int ## traces with a pick
    fittedFrom*: string
      ## which traces the model was fitted from when not all of them ("the
      ## hydrophone traces", "the components shown"); "" for all
    thresholdMs*: float64 ## the record's limit (ms): `rule.limitMs`
    why*: string ## state `bkFailed`: the reason in words
    picks*: seq[FirstBreakPick]
      ## the picker's result per trace of the record, as picked: the record's noisy-trace
      ## test (`core/recordqc`) uses it, so a record is picked once for both
    fit*: ShotFit ## the model's fit to the confident picks, shared with that test
    hasFit*: bool ## `fit` was made (the traces have offsets)
    offsetAbs*: seq[float64]
      ## per trace of the record: the size of its offset the model used; NaN for none (the
      ## given model is evaluated at these)
    given*: BreakModel
      ## the model the user gave, when `withModel` made this result's times from it: the
      ## fit's numbers (`fit`) are then not what the bars show
    isGiven*: bool ## the model times are the given model's (`withModel`)
    compared*: int ## traces whose pick is comparable with the model (`rule.nComparable`)
    offModel*: int ## traces flagged, off the model or off their neighbours (`rule.nFlagged`)
    medianDiffMs*: float64 ## of the comparable, the median of pick less model; NaN for none
    rule*: BreakRule ## what the rule found, per trace and for the record
    geometry*: RuleGeometry ## where the traces are, as the rule needs it
    pickedOn*: PickBasis = pbAsRecorded
      ## what the picks shown were made on: the smoothed copy (the guided passes' picks, when
      ## they are the ones shown), or the samples as recorded (also when smoothing was asked
      ## and could not be done: `pickNote` says why)
    highCutHz*: float64 ## with `pbSmoothed`: the high cut's corner (Hz); 0 for none
    pickWindowMs*: float64 = FirstPassWindowMs
      ## the picker's window of the picks shown (ms): `GuidedWindowMs` for the guided passes'
      ## picks, else the first pass's
    pickNote*: string ## when smoothing was asked and not done, why, in words
    twoPass*: bool ## the picks are those of the second, guided pass
    passNote*: string
      ## when the second pass was not made, why, in words (the first-pass picks stand)
    guided*: GuideState ## whether the picks are the model shown's (`guideNote`)
    guidedBy*: BreakModel
      ## with `gdMaking` or `gdFailed`: the model the picks shown were guided by (`BreakModel()`:
      ## the record's fit)
    guideWhy*: string ## with `gdFailed`: why picking for the model shown did not finish
    receiverGather*: bool
      ## The picker used source stations for neighbours, as on a receiver gather.
    cmpGather*: bool
      ## The displayed picks belong to a CMP bin, which has no single receiver.
    snrDb*: seq[float64]
      ## per trace of the record: its signal-to-noise ratio in dB (`core/snrwindows`) around the
      ## default fit's time, independent of the picks shown and any given model. NaN for none
    snrWhy*: seq[SnrReason] ## per trace: why it has no `snrDb` (`snMeasured` when it has one)
    snrCarry*: seq[SnrCarry]
      ## per trace: what its `snrDb` adds to its station's mean (`carriesOf`); `scNone` without
      ## one, or when another trace of its node carries the node's
    snrGapMs*: float64 ## the guide window of the default fit, between the two SNR windows
    snr*: SnrSummary ## the median of `snrDb` and how many traces have a value
    revision*: int ## bumped when the lists change

func sameRecord*(a, b: BreakKey): bool =
  ## Whether `a` and `b` are of the same record as it is now: everything but the guide (the
  ## given model the second pass was guided by). What the guided passes read (`pick`) is of
  ## the record: its picks, and the noisy-trace test's, differ with it. A result stays the record's when the given
  ## model changes; only its guided picks are made again.
  a.file == b.file and a.gather == b.gather and a.keys == b.keys and a.killed == b.killed and
    a.off == b.off and a.pick == b.pick

func supersededBy*(old, wanted: BreakKey): bool =
  ## Whether a result of `old` is out of date for a panel that wants `wanted`: the same record
  ## of the same file whose keys (a join, a header edit) or killed traces differ. Results that
  ## differ only in the guide, the components switched off or what the picking reads
  ## (`pick`) are other panels' own: each is kept, and none given up for another's.
  old.file == wanted.file and old.gather == wanted.gather and
    (old.keys != wanted.keys or old.killed != wanted.killed)

const
  PickHighCutHz* = 60.0
    ## the corner (-6 dB, zero phase) of the high cut the guided passes pick on, at most
  PickHighCutSlope* = 24.0   ## its slope, dB per octave (effective: two passes of two poles)
  PickCutNyquistShare* = 0.8 ## the cut is at most this share of the record's Nyquist frequency
  PickMinCutHz* = 40.0
    ## the cut must lie two octaves above 10 Hz, the lowest break frequency the picker
    ## expects, else the picks are made on the samples as loaded
  GuidedWindowMs* = 40.0
    ## the picker's window in the guided passes (its energy and amplitude windows): a
    ## wavelet that builds over some 50 ms needs more than the first pass's 20 ms

func pickCutHz*(dtMs: float64): float64 =
  ## The corner of the high cut the guided passes pick on at sample interval `dtMs`: the
  ## smaller of `PickHighCutHz` and `PickCutNyquistShare` of the Nyquist frequency; 0 when
  ## that leaves less than `PickMinCutHz` (a coarse interval) or `dtMs` is not usable.
  if not (dtMs > 0 and dtMs < Inf): return 0
  let cut = min(PickHighCutHz, PickCutNyquistShare * 500.0 / dtMs)
  if cut >= PickMinCutHz: cut else: 0

const
  OffModelMs* = LimitFloorMs
    ## the smallest limit (ms) beyond which a trace is off: the record's limit is this or three
    ## sigmas of its comparable residuals, whichever is larger (`core/breakrule`)
  MaxBreakRecords* = 6 ## results kept, at most, with the jobs in flight
  MaxGuidesPerRecord* = 3
    ## results of one record (each guided by another model) kept, at most, unless more are wanted

func isHydrophone(k: TraceKeys): bool =
  if k.sensorType == 1: true
  elif k.sensorType == 0: kindOf(componentOf(k)) == ckHydrophone and componentOf(k) != 0
  else: false

func fitMask*(keys: openArray[TraceKeys]; off: openArray[uint8]): tuple[mask: seq[bool];
    what: string] =
  ## Which traces of a record the model is fitted from: all of them, unless
  ## the record has several components (distinct, non-zero). The model is
  ## a function of offset alone, so one kind of sensor serves every trace;
  ## geophone components of unrotated nodes are never fitted together: the
  ## hydrophone traces when there are any, else the one component shown
  ## (`off` are those the panel switches off) that comes first in button
  ## order (vertical, inline, crossline, others), whatever the others.
  result.mask = newSeq[bool](keys.len)
  var seen: seq[uint8]
  var hydro = false
  for k in keys:
    if k.isSeismic:
      let c = componentOf(k)
      if c != 0 and c notin seen: seen.add c
      if isHydrophone(k): hydro = true
  if seen.len <= 1:
    for i in 0 ..< keys.len: result.mask[i] = true
    return
  var chosen = 0'u8
  var best = high(int)
  for c in seen:
    if c notin off and (rankOf(c) < best or (rankOf(c) == best and c < chosen)):
      (chosen, best) = (c, rankOf(c))
  for i, k in keys:
    result.mask[i] = if hydro: isHydrophone(k) else: chosen != 0 and componentOf(k) == chosen
  result.what = if hydro: "the hydrophone traces" else: "the " & nameOf(chosen) & " traces"

func known(x: float64): bool {.inline.} = not x.isNaN

func place*(b: FirstBreaks; trace: int): int {.inline.} =
  ## The index of file trace `trace` in the lists; -1 when it is not in the record.
  let i = trace - b.first
  if i >= 0 and i < b.pickMs.len and b.state == bkDone: i else: -1

func onFirstPick(b: FirstBreaks; i: int): bool {.inline.} =
  ## Whether trace `i` (of the record) is shown with its first pass's pick: far off the model,
  ## or compared on that pick (the guided one was not comparable). The time is `firstMs`.
  ## A confidence (`firstConf`) is not required here: `confidenceOf` reads it when it is there.
  i < b.geometry.firstMs.len and
    ((i < b.rule.farOff.len and b.rule.farOff[i]) or
    (i < b.rule.firstPick.len and b.rule.firstPick[i]))

func pickOf*(b: FirstBreaks; trace: int): float64 =
  ## The pick of file trace `trace`, in file time (ms); NaN for none. A trace far off the
  ## model (`rule.farOff`) uses the first pass's pick, which is where the break was found
  ## (the guided pass found none in its window); so does a trace compared on its first
  ## pass's pick (`rule.firstPick`). Still file time: the bars and the status-bar pick add
  ## the edit shift (`displayShiftMs`) on top; this value is not changed.
  let i = b.place(trace)
  if i < 0: NaN
  elif b.onFirstPick(i): b.geometry.firstMs[i]
  else: b.pickMs[i]

func modelOf*(b: FirstBreaks; trace: int): float64 =
  ## The model's time for file trace `trace`, in file time (ms); NaN for none. It is a
  ## function of offset for the record and is not moved by an edit.
  let i = b.place(trace)
  if i >= 0 and i < b.modelMs.len: b.modelMs[i] else: NaN

func confidenceOf*(b: FirstBreaks; trace: int): float64 =
  ## The confidence of the pick of file trace `trace`; 0 for none.
  let i = b.place(trace)
  if i >= 0 and b.onFirstPick(i) and i < b.geometry.firstConf.len: b.geometry.firstConf[i]
  elif i >= 0 and i < b.confidence.len: b.confidence[i]
  else: 0.0

func differenceMs*(b: FirstBreaks; trace: int): float64 =
  ## Pick less model for file trace `trace`. NaN if either time is missing or the pick has
  ## an earlier onset the record's line did not settle.
  let (p, m) = (b.pickOf(trace), b.modelOf(trace))
  if known(p) and known(m) and b.place(trace) notin b.earlierMs: p - m else: NaN

func mismatched*(b: FirstBreaks; trace: int): bool =
  ## Whether file trace `trace` is flagged: off the model (its residual past the record's
  ## limit) or off its neighbours (`core/breakrule`). A trace with no break found never is.
  let i = b.place(trace)
  i >= 0 and i < b.flagged.len and b.flagged[i]

func comparableOf*(b: FirstBreaks; trace: int): bool =
  ## Whether the pick of file trace `trace` was compared with the model: confident and not
  ## grossly off it.
  let i = b.place(trace)
  i >= 0 and i < b.rule.comparable.len and b.rule.comparable[i]

func faintOf*(b: FirstBreaks; trace: int): bool =
  ## Whether the pick of file trace `trace` is drawn faint: of low confidence, or (with a model)
  ## no break found at it, or the trace lies beyond the offsets where breaks are seen. A trace
  ## far off the model, or compared on its first pass's pick, is not: its pick is a confident one.
  let i = b.place(trace)
  if i < 0 or i >= b.confidence.len: false
  elif b.onFirstPick(i): false
  elif b.confidence[i] < ConfidentPick: true
  else:
    (i < b.rule.noBreak.len and b.rule.noBreak[i]) or
      (i < b.rule.beyond.len and b.rule.beyond[i])

func snrOf*(b: FirstBreaks; trace: int): float64 =
  ## The signal-to-noise ratio of file trace `trace`, in dB; NaN for none (`snrWhyOf`).
  let i = b.place(trace)
  if i >= 0 and i < b.snrDb.len: b.snrDb[i] else: NaN

func snrWhyOf*(b: FirstBreaks; trace: int): SnrReason =
  ## Why file trace `trace` has no signal-to-noise ratio; `snMeasured` when it has one, or
  ## when the record has no result for it.
  let i = b.place(trace)
  if i >= 0 and i < b.snrWhy.len: b.snrWhy[i] else: snMeasured

func snrCarryOf*(b: FirstBreaks; trace: int): SnrCarry =
  ## What the value of file trace `trace` adds to its station's mean SNR (`SnrCarry`);
  ## `scNone` when the record has no result for it.
  let i = b.place(trace)
  result = if i >= 0 and i < b.snrCarry.len: b.snrCarry[i] else: scNone

func setRule*(b: var FirstBreaks) =
  ## Applies the rule (`applyRule`) to the picks and the model times of `b`, and sets
  ## `flagged`, `thresholdMs`, `compared`, `offModel` and `medianDiffMs` from it, so the
  ## flags, the counts and the words are one finding. A pick left doubtful behind an earlier
  ## onset (`earlierMs`) is left out of the comparisons, including the fallback to a first-pass
  ## pick.
  let n = b.pickMs.len
  let intercept = if b.isGiven: b.given.interceptMs
                  elif b.hasFit: b.fit.interceptMs
                  else: NaN
  if b.earlierMs.len == 0:
    b.rule = applyRule(b.pickMs, b.confidence, b.modelMs, b.geometry, b.isGiven, intercept)
  else:
    var geometry = b.geometry
    if geometry.eligible.len != n:
      geometry.eligible = newSeq[bool](n)
      for live in geometry.eligible.mitems: live = true
    for i in b.earlierMs.keys:
      geometry.eligible[i] = false
    b.rule = applyRule(b.pickMs, b.confidence, b.modelMs, geometry, b.isGiven, intercept)
  b.flagged = b.rule.flagged
  b.flagged.setLen n
  b.thresholdMs = b.rule.limitMs
  b.compared = b.rule.nComparable
  b.offModel = b.rule.nFlagged
  b.medianDiffMs = b.rule.medianMs

func shiftOf(b: FirstBreaks; trace: int): float64 =
  ## Header alignment in ms from file trace `trace` to the picker's `originMs`.
  ## Returns 0 when the trace has no alignment.
  let i = b.place(trace)
  if i >= 0 and i < b.shiftMs.len and not b.shiftMs[i].isNaN: b.shiftMs[i] else: 0.0

func plotShift*(b: FirstBreaks; trace: int; plotT0Ms: float64): float64 {.inline.} =
  ## Alignment to add to the file times of `trace` for the plot's axis in ms.
  ## `plotT0Ms` is the panel layout's origin, which follows the traces it shows.
  b.shiftOf(trace) + (plotT0Ms - b.originMs)

func withModel*(b: FirstBreaks; m: BreakModel): FirstBreaks =
  ## `b` as the overlay shows it with the model `m`: unchanged when `m` is not given (or
  ## has no velocity) or `b` is not done. Otherwise the model times are `m`'s at each
  ## trace that has an offset (no model at one without), and the rule (`setRule`) is applied
  ## to them: the traces off it are flagged, the record is summed up. The picks, and `fit` (the
  ## noisy-trace test's), are unchanged.
  if b.state != bkDone or not m.given or b.offsetAbs.len != b.pickMs.len: return b
  result = b
  result.given = m
  result.isGiven = true
  result.modelled = 0
  for i in 0 ..< b.pickMs.len:
    let t = m.modelMs(b.offsetAbs[i])
    result.modelMs[i] = t
    if not t.isNaN: inc result.modelled
  result.setRule()

func hasModel*(b: FirstBreaks): bool =
  ## Whether the model could be fitted: some trace has a model time.
  b.state == bkDone and b.modelled > 0

func signedMs(x: float64): string =
  (if x >= 0: "+" else: "") & formatFloat(x, ffDecimal, 1) & " ms"

func windowWords(ms: float64): string =
  ## The guided half-window as a whole number of milliseconds.
  $int(round(ms))

func flaggedWords*(r: BreakRule): string =
  ## The flagged count and what it is made of: "N flagged (M of K compared off the model, P off
  ## their neighbours, F far off)". The far-off traces are not among the K compared.
  $r.nFlagged & " flagged (" & $r.nOffModel & " of " & $r.nComparable &
    " compared off the model, " & $r.nOffNeighbours & " off their neighbours, " & $r.nFarOff &
    " far off)"

func givenWords*(b: FirstBreaks): string =
  ## What the given model finds in the record, in a line: the median of pick less model and
  ## the traces flagged (`flaggedWords`); "" when the model is not the given one.
  if not b.isGiven: return ""
  if b.compared == 0:
    return if b.rule.nNoBreak + b.rule.nFarOff > 0: "Given model: no pick lies within " &
        b.rule.guideWindowMs.windowWords & " ms of it: it does not fit this record; " &
        b.rule.flaggedWords
    else: "Given model: no confident pick to compare it with"
  "Given model: median pick less model " & b.medianDiffMs.signedMs & ", " &
    b.rule.flaggedWords & ", limit " & formatFloat(b.thresholdMs, ffDecimal, 1) & " ms"

func givenShort(b: FirstBreaks): string =
  ## `givenWords` for the strip's note, which is short.
  if b.compared == 0:
    if b.rule.nNoBreak + b.rule.nFarOff > 0:
      "no pick within " & b.rule.guideWindowMs.windowWords & " ms of it"
    else: "no pick to compare"
  else: "median " & b.medianDiffMs.signedMs & ", " & $b.offModel & " flagged"

func modelNote*(b: FirstBreaks): string =
  ## Why the overlay shows no model bars, in plain words; "" when it does
  ## (or while it is being made).
  if b.state != bkDone or b.hasModel: return ""
  if b.source == bsNone:
    "The model needs source-receiver offsets: import a survey, or open a file whose traces " &
      "carry coordinates. Only the picks are shown."
  elif b.picked == 0:
    "No first break could be picked in this record, so there is no model."
  elif b.used < MinTrimmedPicks:
    "Too few confident picks that hold together (" & $b.used & ", at least " &
      $MinTrimmedPicks & " are needed) to fit a model. Only the picks are shown, as the " &
      "first pass found them."
  else:
    "The confident picks all lie at one offset, so no model can be fitted. " &
      "Only the picks are shown."

func statusWords*(b: FirstBreaks): string =
  ## What the overlay says of itself in its key above the plot: that it is
  ## working, why it failed, or why it has no model (`modelNote`, shorter);
  ## "" when it is complete.
  case b.state
  of bkComputing: "Finding the first breaks..."
  of bkFailed: "First breaks: " & b.why
  of bkDone:
    if b.isGiven and b.hasModel: b.givenShort
    elif b.modelNote.len == 0:
      if b.fittedFrom.len > 0: "Model fitted to " & b.fittedFrom else: ""
    elif b.source == bsNone: "The model needs a survey or coordinates: picks only"
    elif b.picked == 0: "No first break could be picked"
    elif b.used < MinTrimmedPicks: "Too few confident picks for a model: picks only"
    else: "No model: the confident picks share one offset"

func ms(x: float64): string = formatFloat(x, ffDecimal, 1) & " ms"

func earlierWords*(b: FirstBreaks; trace: int; shiftMs = 0.0): string =
  ## Why the pick of file trace `trace` cannot be judged, or "" without an earlier onset
  ## in doubt. The onset is in file time plus `shiftMs`, the same edit shift as the displayed
  ## pick.
  let onset = b.earlierMs.getOrDefault(b.place(trace), NaN)
  if known(onset): "cannot judge: earlier onset at " & ms(onset + shiftMs) else: ""

func otherOf*(b: FirstBreaks; trace: int): float64 =
  ## The time the record's line did not take for the pick of file trace `trace` (`pickOf`), in
  ## file time (ms). NaN when the line settled nothing on that trace.
  let i = b.place(trace)
  if i < 0: NaN
  elif b.onFirstPick(i): b.firstOtherMs.getOrDefault(i, NaN)
  else: b.otherMs.getOrDefault(i, NaN)

func lineWords*(b: FirstBreaks; trace: int; shiftMs = 0.0): string =
  ## What the record's line did to the pick of file trace `trace`, with the time it did not take
  ## (file time plus `shiftMs`, as in `earlierWords`). "" when it settled nothing there.
  let other = b.otherOf(trace)
  if not known(other): ""
  elif other > b.pickOf(trace): "moved from " & ms(other + shiftMs) & " by the record's line"
  else: "kept by the record's line over an earlier onset at " & ms(other + shiftMs)

func displayShiftMs*(e: FileEdits; trace: int; dtMs: float64; ruleKilled = false): float64 =
  ## The display-time move to add to a file-time pick so it sits where the plot draws the
  ## shifted samples. The stored pick stays file time. The move is `snappedShiftMs` (the
  ## milliseconds `applyStoredShift` applies: positive later, whole samples). 0 when the
  ## trace is killed (the reader does not shift a failed row; `ruleKilled`: a project rule
  ## kills it) or it has no shift.
  if ruleKilled or e.has(teKilled, trace): return 0.0
  snappedShiftMs(e.shiftOf(trace), dtMs)

func readoutText*(b: FirstBreaks; trace: int; edits = FileEdits(); ruleKilled = false): string =
  ## The overlay's words for file trace `trace`, for the status bar. The model time is
  ## file time (`modelOf`). The pick time is display time: file time (`pickOf`) plus the
  ## edit shift the plot applies (`displayShiftMs`), so it matches the pick bar on the
  ## drawn trace. An earlier onset in doubt uses the same edit shift and replaces the
  ## difference with a reason; the time the record's line did not take (`lineWords`) uses it
  ## too. The difference is display pick less the file-time model. "" when the trace has
  ## neither time nor an SNR result. A killed or dead trace keeps its reason and the record's
  ## median even without a time.
  let shift = displayShiftMs(edits, trace, b.dtMs, ruleKilled)
  let (p, m) = (b.pickOf(trace) + shift, b.modelOf(trace))
  let i = b.place(trace)
  if not (known(p) or known(m) or i in 0 ..< b.snrDb.len): return ""
  result = "first break: "
  if known(m): result.add "model " & ms(m) else: result.add "no model"
  result.add ", "
  if known(p): result.add "pick " & ms(p) else: result.add "no pick"
  let earlier = b.earlierWords(trace, shift)
  let d = p - m
  if earlier.len > 0: result.add ", " & earlier
  elif known(d): result.add ", " & signedMs(d)
  let line = b.lineWords(trace, shift)
  if line.len > 0: result.add ", " & line
  if i >= 0 and i < b.rule.flagged.len:
    if i < b.rule.firstPick.len and b.rule.firstPick[i]:
      result.add ", the first pass's pick (the guided one was not within the window)"
    if b.rule.offModel[i]: result.add ", off the model"
    if b.rule.offNeighbours[i]: result.add ", off its neighbours"
    if b.rule.farOff[i]: result.add ", far off the model"
    if b.rule.noBreak[i]: result.add ", no break found"
    if b.rule.beyond[i]: result.add ", beyond the offsets where breaks are seen"
  if i >= 0 and i < b.snrDb.len:
    result.add ", " & snrText(b.snrDb[i], b.snrWhy[i])
    let record = b.snr.summaryWords
    if record.len > 0: result.add " (" & record & ")"

func velocityUnit*(u: SurveyUnit): string =
  ## The unit the fitted velocity is read in, as the f-k's velocity label follows the
  ## file's units: "m/s", "ft/s", else "offset units per second" (the unit is not named).
  case u
  of suMetres: "m/s"
  of suFeet, suUsFeet: "ft/s"
  else: "offset units per second"

func velocityShort*(u: SurveyUnit): string =
  ## `velocityUnit` as the key writes it: "units/s" where the unit is not named.
  case u
  of suMetres: "m/s"
  of suFeet, suUsFeet: "ft/s"
  else: "units/s"

func lengthUnit(u: SurveyUnit): string =
  case u
  of suMetres: "m"
  of suFeet, suUsFeet: "ft"
  else: "offset units"

func offsetsFrom*(b: FirstBreaks): string =
  ## Where the offsets the model used came from, in words; "" when it has none. Only the
  ## traces the survey gave count as the survey's: a record with some of them says how many.
  if b.source == bsNone: return ""
  if b.fromPositions == 0: "the file's own headers"
  elif b.fromPositions >= b.withOffset: "the imported survey"
  else: "the imported survey for " & $b.fromPositions & " of " & $b.withOffset &
    " traces, the file's own headers for the rest"

func offsetsSentence*(b: FirstBreaks): string =
  ## `offsetsFrom` as a sentence of the key's tooltip; "" when there are no offsets.
  if b.source == bsNone: return ""
  result = "Offsets from " & b.offsetsFrom & "."
  if b.fromPositions > 0 and b.headerDiffers:
    result = "Offsets from the imported survey's positions (the trace table and status bar " &
      "show the headers' offsets)."

func fitModel*(fit: ShotFit): BreakModel =
  ## `fit`'s velocity or velocities, intercept and crossover as a given model; the default
  ## model (not given) without a velocity.
  if not (fit.v1 > 0 and fit.v1 < Inf): return BreakModel()
  let two = fit.v2 > 0 and fit.v2 < Inf and fit.crossover > 0 and fit.crossover < Inf
  BreakModel(source: bmGiven, v1: fit.v1, interceptMs: fit.interceptMs,
    v2: (if two: fit.v2 else: 0.0), crossover: (if two: fit.crossover else: 0.0)).bounded

func segments*(b: FirstBreaks): int =
  ## The model's straight segments: 0 when it has no fit, 1 or 2.
  if not (b.hasModel and b.hasFit): 0
  elif b.fit.v2.isNaN or b.fit.crossover.isNaN or b.fit.crossover == Inf: 1
  else: 2

func number(x: float64): string =
  if x.isNaN or abs(x) == Inf: "?" else: $int(round(x))

const
  PlausibleMinMps* = 120.0    ## the slowest first-break velocity taken as physical (m/s)
  PlausibleMaxMps* = 30_000.0 ## the fastest (m/s)
  TypicalMps = 3000.0         ## what the factor of a wrong scale is reckoned against (m/s)

func unitInMetres(u: SurveyUnit): float64 =
  ## The offsets' unit in metres; 0 when the unit is not a length that is known.
  case u
  of suMetres: 1.0
  of suFeet: 0.3048
  of suUsFeet: 1200.0 / 3937.0
  else: 0.0

func scaleWords*(b: FirstBreaks; unit: SurveyUnit): string =
  ## A statement that the offsets look wrongly scaled, when the first segment's velocity lies
  ## outside the physical range of a first break (`PlausibleMinMps` to `PlausibleMaxMps`) for
  ## the offsets' `unit`, with the factor it is out by against a typical 3000 m/s (the nearest
  ## power of ten); "" when it is in range or there is no fit. When the unit is no length that
  ## is known, the range runs from the metre floor to the foot ceiling, so that an error of
  ## 100 times is still caught. The model is shown as it is: nothing is corrected.
  if not b.hasFit or b.segments == 0: return ""
  let m = unit.unitInMetres
  let v = b.fit.v1
  if not (v > 0 and v < Inf): return ""
  let known = m != 0
  let lo = PlausibleMinMps / (if known: m else: 1.0)
  let hi = PlausibleMaxMps / (if known: m else: 0.3048)
  if v >= lo and v <= hi: return ""
  let power = int(round(log10(v * (if known: m else: 1.0) / TypicalMps)))
  let factor = "1" & repeat('0', min(abs(power), 30))
  let by = if power >= 0: "about " & factor & " times too large"
           else: "about " & factor & " times too small"
  result = "The offsets look wrongly scaled: the fitted velocity, " & number(v) & " " &
    unit.velocityUnit & ", is not a first-break velocity (" & number(lo) & " to " &
    number(hi) & " " & unit.velocityUnit & "), " & by &
    " against a typical one. The model is shown as fitted; check the offsets' scale (the " &
    "vendor map, the coordinate scalar, the units)."

func fitRefusal*(b: FirstBreaks; unit = suNotGiven): string =
  ## Why the record's fit cannot be kept as a given model, in words; "" when it can (or there
  ## is no fit). A velocity above what a given model takes (`MaxBreakVelocity`) would be cut
  ## to it, a model that is not the fit: it is refused. It names the segment that is above the
  ## limit, and says the offsets are probably wrongly scaled only when `scaleWords` (for the
  ## offsets' `unit`) says so too.
  if not b.hasFit: return ""
  let two = b.segments == 2
  let (v1, v2) = (b.fit.v1, if two: b.fit.v2 else: 0.0)
  var which = ""
  var top = 0.0
  if v1 > MaxBreakVelocity and v1 < Inf:
    which = if two: "first velocity" else: "velocity"
    top = v1
  elif v2 > MaxBreakVelocity and v2 < Inf:
    which = "second velocity"
    top = v2
  if which.len > 0:
    result = "The fit's " & which & " (" & number(top) & ") is above the " &
      number(MaxBreakVelocity) & " a given model takes, so it is not kept"
    if b.scaleWords(unit).len > 0:
      result.add ": the offsets of this record are probably wrongly scaled"

func fitAsModel*(b: FirstBreaks): BreakModel =
  ## The record's fit (its velocity or velocities, intercept and crossover) as a given
  ## model: what "Use this record's fit" keeps, to hold for the other records. It is the fit
  ## to the trimmed picks of the second pass, so a stretch of noise picks does not set a
  ## segment. Without a fit (no velocity), or with one `fitRefusal` refuses (a velocity the
  ## given model cannot hold), the default model (not given).
  if not b.hasFit or b.fitRefusal.len > 0: BreakModel() else: b.fit.fitModel

const UnitFromSurvey* =
  "The unit is taken from the project's survey: the file names none."

func guideWords(m: BreakModel): string =
  if m.given: "another given model" else: "the record's fit"

func guideNote*(b: FirstBreaks): string =
  ## When the picks shown were guided by another model than the one shown (`guided`), in words;
  ## "" when they are the model shown's.
  case b.guided
  of gdOwn: ""
  of gdMaking:
    "The picks shown were guided by " & guideWords(b.guidedBy) &
      ": those guided by this model are being made."
  of gdFailed:
    "The picks guided by this model could not be made (" & b.guideWhy &
      "): the picks shown were guided by " & guideWords(b.guidedBy) & "."

func ruleWords*(b: FirstBreaks; unit: SurveyUnit): string =
  ## What the rule found in the record, in plain words, with the limits and the statements about
  ## the model and the source; "" without a model.
  if not b.hasModel: return ""
  let r = b.rule
  result = $r.nComparable & " traces compared with the model, " & $r.nNoBreak &
    " with no break found within the offsets where breaks are seen, " & $r.nBeyond &
    " beyond those offsets (never a finding), " & $r.nFarOff & " far off the model (a break " &
    r.guideWindowMs.windowWords & " to " & $int(FarOffMaxMs) & " ms from it), " & $r.nOffModel &
    " off the model, " & $r.nOffNeighbours & " off their neighbours; " & $r.nFlagged & " flagged"
  if r.nFirstPick > 0:
    result.add "\n" & $r.nFirstPick & " of the traces compared are compared on the first " &
      "pass's pick: the guided pick was on its window's edge or not within " &
      r.guideWindowMs.windowWords & " ms of the model"
  if not r.limitMs.isNaN:
    result.add "\nOff the model: more than " & formatFloat(r.limitMs, ffDecimal, 1) &
      " ms away (3 sigmas of the picks' own scatter, " & formatFloat(r.sigmaMs, ffDecimal, 1) &
      " ms, not less than " & $int(LimitFloorMs) & " ms)"
    if not r.stationLimitMs.isNaN:
      result.add "\nOff its neighbours: more than " & formatFloat(r.stationLimitMs, ffDecimal, 1) &
        " ms from what the stations beside it say"
  if b.isGiven and r.mismatch:
    # the model is the likelier fault: the rule says nothing of the source then
    result.add "\nThe given model does not match this record's breaks"
    if b.hasFit:
      result.add ": the record's own fit is " & number(b.fit.v1) & " " & unit.velocityUnit
      if b.segments == 2:
        result.add " (" & number(b.fit.v2) & " beyond " & number(b.fit.crossover) & ")"
      result.add " with an intercept of " & formatFloat(b.fit.interceptMs, ffDecimal, 1) & " ms"
  if b.cmpGather:
    result.add "\nA CMP gather can include several shots and receivers. The shot statics " &
      "are not removed."
  else:
    let s = r.statementWords(b.receiverGather)
    if b.receiverGather: result.add "\n" & GatherShotNote
    if s.len > 0: result.add "\nThe record: " & s
  if b.passNote.len > 0: result.add "\n" & b.passNote
  let g = b.guideNote
  if g.len > 0: result.add "\n" & g

func modelWordsOf(b: FirstBreaks; unit: SurveyUnit): string =
  ## What the model is, for the key's tooltip: a straight-line refraction fit to this
  ## record's own picks against offset, with no velocity typed in, the fitted velocity or
  ## velocities (`unit`: the offsets' unit, per second), the intercept, the crossover offset
  ## with two segments, the picks it was fitted to and where the offsets came from.
  ## "" without a model.
  let (v, len) = (unit.velocityUnit, unit.lengthUnit)
  if b.isGiven:
    if not b.hasModel: return ""
    let m = b.given
    result = "The model is the one you gave, the same for every record: the expected " &
      "first break is the intercept plus the offset over the velocity" &
      (if m.segments == 2: ", then the second velocity beyond the crossover" else: "") &
      ". It is not fitted to the picks, so a trace whose pick is off it points to a source " &
      "named or placed wrongly, or a wrong station."
    result.add "\nVelocity: " & number(m.v1) & " " & v
    if m.segments == 2:
      result.add "\nBeyond " & number(m.crossover) & " " & len & " offset: " & number(m.v2) &
        " " & v
    result.add "\nIntercept: " & formatFloat(m.interceptMs, ffDecimal, 1) & " ms"
    result.add "\n" & b.givenWords
    result.add "\n" & b.offsetsSentence
    let sc = b.scaleWords(unit)
    if sc.len > 0: result.add "\n" & sc
    let w = b.ruleWords(unit)
    if w.len > 0: result.add "\n" & w
    return
  let n = b.segments
  if n == 0: return ""
  result = "The model is a straight-line refraction fit to " &
    (if b.cmpGather: "the picks of this CMP gather"
      elif b.receiverGather: "the picks of this receiver's gather"
      else: "this record's own picks") &
    " against offset. No velocity is typed in: it is found from the picks."
  if n == 1:
    result.add "\nVelocity: " & number(b.fit.v1) & " " & v
  else:
    result.add "\nVelocities: " & number(b.fit.v1) & " " & v & " near the source, " &
      number(b.fit.v2) & " " & v & " beyond " & number(b.fit.crossover) & " " & len &
      " offset"
  result.add "\nIntercept: " & formatFloat(b.fit.interceptMs, ffDecimal, 1) & " ms"
  result.add "\nFitted to " & $b.used & " confident picks that agree with it (picks far from " &
    "the line are left out, so noise at long offsets does not set it)"
  if b.fittedFrom.len > 0: result.add " (" & b.fittedFrom & ")"
  result.add "\n" & b.offsetsSentence
  let sc = b.scaleWords(unit)
  if sc.len > 0: result.add "\n" & sc
  let w = b.ruleWords(unit)
  if w.len > 0: result.add "\n" & w

func modelWords*(b: FirstBreaks; unit: SurveyUnit; fromSurvey = false): string =
  ## `modelWordsOf`, with a line saying where the unit came from when it is the survey's
  ## (`fromSurvey`: the file names none), and the count of picks with an earlier onset
  ## in doubt.
  result = b.modelWordsOf(unit)
  if result.len > 0 and fromSurvey: result.add "\n" & UnitFromSurvey
  if b.earlierMs.len > 0:
    result.addSep("\n")
    result.add "Cannot judge picks with an earlier onset: " & $b.earlierMs.len

type KeyParts* = object
  ## What the overlay's key shows (it is one width whatever the model).
  given*: bool ## the model is the given one: a small marker says so
  off*: string ## "358 off" when some traces are off the given model; else ""

func keyParts*(b: FirstBreaks): KeyParts =
  ## The key's two small extras: the marker for a given model and the count of traces
  ## off it. The velocity, intercept, median and where offsets came from are the tooltip's.
  result = KeyParts(given: b.isGiven and b.hasModel)
  if result.given and b.offModel > 0: result.off = $b.offModel & " off"

const ScaleNote* = "offsets look wrongly scaled"
  ## What the key says beside itself when `scaleWords` has something to say (the tooltip has
  ## the rest).

func keyNote*(b: FirstBreaks): string =
  ## The words the key shows beside itself: the overlay's own words while it is working,
  ## failed or has no model, or that the picks shown were guided by another model; "" once it
  ## has its own (the tooltip says the rest).
  if b.state == bkDone and b.hasModel:
    case b.guided
    of gdOwn: ""
    of gdMaking: "picking again for this model..."
    of gdFailed: "picks of " & guideWords(b.guidedBy) & ": " & b.guideWhy
  else: b.statusWords

func firstSentence(words: string): string =
  ## The first sentence of `words`, without its full stop, its first letter small: the reason
  ## a filter gives.
  let stop = words.find(". ")
  result = if stop >= 0: words[0 ..< stop] else: words.strip(leading = false, chars = {'.'})
  if result.len > 0: result[0] = result[0].toLowerAscii

type BreakFilterHits* = object
  ## What the map's first-break filters (`BreakFilters`) find in a record: the overlay's flags.
  offModel*, offNeighbours*: FilterHits
  notJudged*: string
    ## Traces with no break found, beyond the usable offsets, or with an earlier onset
    ## in doubt, in a line ("" when none).

func filterHitsOf*(b: FirstBreaks; base: int): BreakFilterHits =
  ## The overlay's flags of `b` (the result as the overlay shows it: `withModel` applied) as the
  ## map's filters: off the model, which holds the traces far off it too (the overlay draws
  ## both alike), and off its neighbours; `base` is the survey-wide id of the file's trace 0.
  ## While the result is being made, `fsComputing`; when it failed, or has no model, not
  ## checked with the overlay's reason.
  template both(s: FilterState; why: string) =
    result.offModel = FilterHits(state: s, note: why)
    result.offNeighbours = FilterHits(state: s, note: why)
  case b.state
  of bkComputing: both(fsComputing, "the first breaks are being found")
  of bkFailed: both(fsNotChecked, "the first breaks could not be found: " & b.why)
  of bkDone:
    if not b.hasModel:
      both(fsNotChecked, b.modelNote.firstSentence)
    else:
      let r = b.rule
      both(fsDone, "")
      for i in 0 ..< min(r.offModel.len, b.pickMs.len):
        if r.offModel[i] or (i < r.farOff.len and r.farOff[i]):
          result.offModel.traces.add base + b.first + i
        if i < r.offNeighbours.len and r.offNeighbours[i]:
          result.offNeighbours.traces.add base + b.first + i
      result.offModel.count = result.offModel.traces.len
      result.offNeighbours.count = result.offNeighbours.traces.len
      result.offModel.note = "traces whose pick is more than " &
        formatFloat(r.limitMs, ffDecimal, 1) & " ms from the model (" & $r.nOffModel &
        "), or whose break was found " & r.guideWindowMs.windowWords & " to " &
        $int(FarOffMaxMs) & " ms from it (" & $r.nFarOff & " far off)"
      result.offNeighbours.note = if r.stationLimitMs.isNaN:
          "traces whose pick differs from those beside it on its receiver line (none has " &
            "enough neighbours to be judged)"
        else: "traces whose pick is more than " & formatFloat(r.stationLimitMs, ffDecimal, 1) &
          " ms from what the stations beside it on its receiver line say"
      var parts: seq[string] = @[]
      if r.nNoBreak > 0:
        parts.add $r.nNoBreak & (if r.nNoBreak == 1: " trace" else: " traces") &
          " with no break found"
      if r.nBeyond > 0:
        parts.add $r.nBeyond & (if parts.len == 0: (if r.nBeyond == 1: " trace" else: " traces")
          else: "") & " beyond the offsets where breaks are seen"
      if b.earlierMs.len > 0:
        let n = b.earlierMs.len
        parts.add $n & (if n == 1: " trace" else: " traces") & " with an earlier onset"
      if parts.len > 0: result.notJudged = "First breaks: " & parts.join("; ") & ": not judged."
