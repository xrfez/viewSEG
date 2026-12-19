## The signal-to-noise ratio of each trace of a record, around the time the record's first-break
## model gives it with default picking, whatever picks are shown. This module defines the
## windows, the columns to read, the reasons for no value and the record's median.
## The job that picks the record reads the samples (`core/firstbreakjobs`).
##
## - **What is measured**: processSEG's windowed SNR (`qc/snr`, estimator `seRatio`, each
##   window's mean removed): the mean power of the `SnrSignalMs` after the model time over that
##   of up to `SnrNoiseMs` before it, the two `gapMs` apart, the model's own guide window
##   (`guideWindowMs` of its scatter, 20 to 100 ms). It is (signal + noise) / noise in dB: noise
##   alone reads about 0 dB. There is no dB floor. The samples are as loaded (a raw sweep
##   record: its correlated view, as the picks are), never filtered.
## - **One value per node**: an unrotated node's motion components (processSEG's `TraceRole`:
##   motion, not rotated, one node) are one unit whose value comes from the sums of their powers
##   (`unitsOf`); every other trace, a hydrophone included, is a unit of its own. A node with a
##   component not measured (`snNodePart`) or a missing axis (`snNodeAxes`) has no value.
##   A node of three unnamed components can share a value when it has one live trace of
##   each of the record's three ordinals (`incompleteOf`). Other unnamed nodes have the
##   reason `snNodeUnnamed`. An unrotated geophone with no known station (`withoutNode`)
##   also has no value. One component alone is never compared. Toward a station's mean each
##   measured unit counts once (`SnrCarry`, `carriesOf`): a node in All alone, any other unit
##   in All and its component's group.
## - **No value** (`SnrReason`): a trace killed or dead, one the picker left out, one with no
##   model time, no room for the noise window before the break or the signal window after it,
##   zero total power or non-finite samples in either window. A flat component can contribute
##   to a node whose total power is positive in both windows.
## - **The record** (`snrSummary`): the median of the measured traces, with how many of the
##   record's traces are measured.

import std/[algorithm, math, strutils]
from parseSEG import TraceKeys, tsLive, tsUnknown
import processSEG/qc/[exclusion, snr]
import components

const
  SnrSignalMs* = 500.0 ## the signal window: this long, from the model time on
  SnrNoiseMs* = 500.0  ## the noise window: up to this long, ending the gap before the model time
  SnrMeaning* = "(signal + noise) / noise in dB: the mean power of the 500 ms after the " &
    "first-break model time over that of up to 500 ms before it, the model's guide window " &
    "between them, each window's mean removed; noise alone reads about 0 dB"
    ## The definition of signal-to-noise shown as `snrMeaning` in the picks summary.

type
  SnrReason* = enum
    ## Why a trace has no signal-to-noise value.
    snMeasured = ""                                        ## it has one
    snKilled = "killed"                                    ## the trace is killed
    snDead = "dead in the headers"                         ## the file marks it dead
    snInterval = "other sample interval"                   ## not the record's interval
    snUnreadable = "unreadable"                            ## its samples could not be read
    snUnit = "offset in another unit"                      ## a gather's trace left out for its offset
    snNoModel = "no first-break model time"                ## the model gives the trace no time
    snNoRoom = "no room before the first break"            ## too few samples for the noise window
    snNoRoomAfter = "no room after the first break"        ## too few samples for the signal window
    snFlat = "constant samples before the first break"     ## no noise to measure against
    snFlatAfter = "constant samples after the first break" ## zero total signal power
    snNotFinite = "samples that are not numbers"           ## a NaN or infinite sample
    snNodePart = "another component of its node is not measured"
      ## an unrotated node's value needs all its components
    snNodeAxes = "its node is not three components, one on each axis"
      ## a node with named axes needs exactly a vertical, an inline and a crossline
      ## (`incompleteOf`); a component dead in the headers has no axis
    snNodeUnnamed = "its node's components name no axis"
      ## an unnamed node lacks the required three live components or record ordinals
    snNoStation = "an unrotated geophone whose node's station is not known"
      ## its components cannot be summed, and one alone is not compared

  SnrCarry* = enum
    ## What a trace's value adds to its station's mean SNR, so that each measured unit counts
    ## once (`carriesOf`).
    scNone ## nothing: no value, or another trace of its node carries the node's
    scOwn ## its own unit's (a hydrophone, a rotated axis): in All and its component's group
    scNode ## its unrotated node's: in All alone, in no component group

  SnrSummary* = object
    ## The record's figure: the median of its measured traces.
    medianDb*: float64 ## NaN when no trace is measured
    measured*: int     ## traces with a value
    traces*: int       ## traces of the record

func snrParams*(gapMs: float64): WindowSnrParams =
  ## The windows relative to a model time: the signal over `0 .. SnrSignalMs`, the noise over
  ## `-(gapMs + SnrNoiseMs) .. -gapMs`; estimator `seRatio` and processSEG's least window
  ## length.
  WindowSnrParams(signalStartMs: 0, signalEndMs: SnrSignalMs,
    noiseStartMs: -(gapMs + SnrNoiseMs), noiseEndMs: -gapMs, estimator: seRatio)

func readSpan*(modelMs, t0Ms, dtMs, gapMs: float64; cols: int): Slice[int] =
  ## The columns of a trace starting at `t0Ms` (`cols` samples every `dtMs`) that the windows
  ## around `modelMs` can reach, one sample wider on each side; empty (`1 .. 0`) for none.
  let lo = floor((modelMs - gapMs - SnrNoiseMs - t0Ms) / dtMs) - 1
  let hi = ceil((modelMs + SnrSignalMs - t0Ms) / dtMs) + 1
  if not (lo <= hi) or hi < 0 or lo > float64(cols - 1): 1 .. 0
  else: int(max(lo, 0)) .. int(min(hi, float64(cols - 1)))

func reasonOf*(p: WindowPowers): SnrReason =
  ## Which window lacks a power. Zero noise is valid for a component because the unit's
  ## total noise determines whether it has a ratio.
  if p.noise.isNaN: snNoRoom
  elif p.signal.isNaN: snNoRoomAfter
  else: snMeasured

func inNode(r: TraceRole): bool {.inline.} =
  r.sensor == scMotion and not r.rotated and r.node >= 0

func withoutNode*(r: TraceRole): bool {.inline.} =
  ## An unrotated motion row that no node holds: its station is not known (`snNoStation`).
  r.sensor == scMotion and not r.rotated and r.node < 0

func unitsOf*(roles: openArray[TraceRole]): seq[seq[int]] =
  ## The units of a record's rows, each a list of rows: the motion rows of one unrotated node
  ## together (`node`), every other row alone; in the order of each unit's first row.
  result = @[]
  var at: seq[int] = @[] # per node id, its unit's index in `result`; -1 for none yet
  for r, role in roles:
    if role.inNode:
      let node = int(role.node)
      while at.len <= node: at.add -1
      if at[node] < 0:
        at[node] = result.len
        result.add @[r]
      else:
        result[at[node]].add r
    else:
      result.add @[r]

func axisOf(k: TraceKeys): ComponentKind {.inline.} =
  kindOf(if k.sensorType != 0: k.sensorType else: componentOf(k))

func incompleteOf*(units: openArray[seq[int]]; roles: openArray[TraceRole];
    keys: openArray[TraceKeys]): seq[SnrReason] =
  ## Each unit's reason for incomplete components, or `snMeasured` if they allow measurement.
  ## A named unrotated node needs one live trace on each of its three axes (`snNodeAxes`).
  ## An unnamed unrotated node needs exactly three live SEG-Y traces of code 1 and sensor
  ## type 0, one of each ordinal 1 to 3, and those three ordinals in the record (`snNodeUnnamed`).
  const ThreeOrdinals = {1'u8, 2, 3}
  var recordOrdinals: set[uint8]
  for k in keys:
    # Match the live rows used by processSEG's traceRolesInto to count components.
    if k.status in {tsLive, tsUnknown}:
      recordOrdinals.incl k.component
  recordOrdinals.excl 0
  result = newSeq[SnrReason](units.len)
  for i, u in units:
    if roles[u[0]].inNode:
      var axes: set[ComponentKind]
      var ordinals: set[uint8]
      for r in u:
        let k = keys[r]
        axes.incl axisOf(k)
        if (k.traceCode, k.sensorType) == (1'i16, 0'u8):
          ordinals.incl k.component
      if axes == {ckOther}:
        if u.len != 3 or ordinals != ThreeOrdinals or recordOrdinals != ThreeOrdinals:
          result[i] = snNodeUnnamed
      elif u.len != 3 or axes != {ckVertical, ckInline, ckCrossline}:
        result[i] = snNodeAxes

func carriesOf*(units: openArray[seq[int]]; roles: openArray[TraceRole];
    keys: openArray[TraceKeys]): seq[SnrCarry] =
  ## Per row, what its value carries when its unit is measured (`SnrCarry`). A unit of one row
  ## carries its own. A node of named axes is carried by its vertical alone. Every component of
  ## a node of three unnamed components carries the node's value: they share one physical
  ## component at the station, of which the job keeps one copy, whichever ordinal comes first.
  result = newSeq[SnrCarry](roles.len)
  for u in units:
    if roles[u[0]].inNode:
      var unnamed = true
      for r in u:
        if axisOf(keys[r]) != ckOther: unnamed = false
      for r in u:
        if unnamed or axisOf(keys[r]) == ckVertical: result[r] = scNode
    else:
      for r in u: result[r] = scOwn

func snrSummary*(snrDb: openArray[float64]): SnrSummary =
  ## The median of the values in `snrDb` that are not NaN, and how many there are of how many.
  var measured: seq[float64] = @[]
  for x in snrDb:
    if not x.isNaN: measured.add x
  result = SnrSummary(medianDb: NaN, measured: measured.len, traces: snrDb.len)
  if measured.len > 0:
    measured.sort()
    let m = measured.len div 2
    result.medianDb = if measured.len mod 2 == 1: measured[m]
                      else: (measured[m - 1] + measured[m]) / 2

func dbWords(x: float64): string = formatFloat(x, ffDecimal, 1) & " dB"

func snrText*(db: float64; why: SnrReason): string =
  ## A trace's value in words: "SNR 12.3 dB", or "SNR not measured: killed".
  if not db.isNaN: "SNR " & dbWords(db)
  elif why == snMeasured: "SNR not measured"
  else: "SNR not measured: " & $why

func summaryWords*(s: SnrSummary): string =
  ## The record's figure in words: "record median SNR 10.4 dB, 40 of 48 measured", or "no trace
  ## of the record measured for SNR"; "" for a record with no traces.
  if s.traces == 0: ""
  elif s.measured == 0: "no trace of the record measured for SNR"
  else:
    "record median SNR " & dbWords(s.medianDb) & ", " & $s.measured & " of " & $s.traces &
      " measured"
