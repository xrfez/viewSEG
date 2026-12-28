## Puts vendor start times into the trace keys of a continuous SEG-D receiver gather.

import std/[math, sets]
import parseSEG
from parseSEG/model/traceindex import mindex
from ./recordingkind import describeRecording, planRecording, rkReceiverContinuous
from ./segmentclock import startFieldDeclared, stationPlace
from ./traceorder import StationPlace

func receiverRepeats(file: SeismicFile): bool =
  # Skip the header pass unless a live receiver and component repeat within one record: a
  # shot file repeats its receivers from record to record, and must not pay a header read
  # for every trace at each open.
  var seen: HashSet[(StationPlace, uint8)]
  result = false
  for i in 0..<file.len:
    if i > 0 and file.index.entries[i].record != file.index.entries[i - 1].record:
      seen.clear()
    let k = file.index.keys[i]
    if k.status in {tsLive, tsUnknown}:
      if seen.containsOrIncl((stationPlace(k), k.component)): return true

proc seismicIntervalMs*(file: SeismicFile): float64 =
  ## First positive finite sample interval in the non-auxiliary keys, in ms, or NaN.
  result = NaN
  for i in 0..<file.len:
    let k = file.traceKeys(i)
    if k.status != tsAuxiliary and k.intervalUs > 0 and k.intervalUs < Inf:
      return k.intervalUs / 1000.0

func unreadWords(why: string): string =
  "the traces' own start times cannot be read now (" & why &
    "): every trace shows its record's time"

proc takeOwnStarts*(file: var SeismicFile; registry: VendorRegistry;
    progress: Progress = nil): tuple[changed: bool; problem: string; traces: seq[int]] =
  ## Applies the slice reader's first-sample times to stored keys only for a continuous
  ## SEG-D receiver gather with multiple segments in one record. Missing starts keep the
  ## record's time. Reports a changed clock for the caller to raise the keys revision, or a
  ## read problem: when one trace header cannot be read (the file was cut short while open,
  ## its drive failed), no key changes.
  ## `traces` are the zero-based indices given a start of their own, ascending.
  ## Progress counts traces. A false reply raises SegCancelledError before any clock changes.
  result = (false, "", @[])
  if file.kind == skSegd and not file.inMemory and startFieldDeclared(file, registry) and
      receiverRepeats(file):
    let dtMs = seismicIntervalMs(file)
    if dtMs > 0:
      let total = int64(file.len)
      var done = 0'i64
      proc check() {.gcsafe.} =
        if progress != nil:
          if not progress(done, total):
            raise newException(SegCancelledError, "cancelled while the start times were read")
      try:
        check() # planRecording marks the mapped read before segmentClock checks trace zero.
        let plan = planRecording(addr file, file.path, dtMs, registry, proc () {.gcsafe.} =
          check()
          inc done, 256) # segmentClock checks every 256 traces
        if plan.clock.unread > 0:
          # A header that was not read looks like a trace without the field. The count is of
          # this pass: the file's own flags (`cutShort`, `readFailed`) stay up after any
          # earlier read, so neither the refusal nor its words ask them.
          result.problem = unreadWords($plan.clock.unread & " of " & $file.len &
            " trace headers could not be read")
        else:
          let facts = describeRecording(plan)
          if facts.kind == rkReceiverContinuous and facts.boundaries > 0:
            for i, t in plan.clock.times:
              if not t.isNaN:
                let first = file.index.keys[i].firstSampleUs
                let origin = file.index.keys[i].timeOrigin
                file.mindex.keys[i].time = t
                file.mindex.keys[i].noteRecordedTime(toFirstSample, int64(round(t * 1e6)))
                result.traces.add i
                result.changed = result.changed or origin != toFirstSample or
                  first != file.index.keys[i].firstSampleUs
      except SegTruncatedError, IOError, OSError:
        result.problem = unreadWords(getCurrentExceptionMsg())
