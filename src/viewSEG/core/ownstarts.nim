## Puts vendor segment clocks into the trace keys of a continuous SEG-D record.

import std/[options, tables]
import parseSEG
from parseSEG/model/traceindex import mindex
from ./segmentclock import FirstSampleTimeField, StartDecoder, startFieldDeclared, startUs,
  stationPlace
from ./shotlog/cellnumbers import toPosixSeconds
from ./traceorder import StationPlace
from ./vendormaps import vendorTrace
import filesystem

const
  ColumnStep = 4096 # `vendorColumnInt` asks its `stop` before every 4096 traces.
  TraceStep = 256

proc readStarts(file: SeismicFile; registry: VendorRegistry; progress: Progress): seq[int64] =
  ## Each trace's start, UTC microseconds, -1 for none. Empty when the headers cannot be read.
  let path = file.path
  let total = int64(file.len)
  proc goesOn(done: int64) =
    if progress != nil and not progress(done, total):
      raise newException(SegCancelledError, "cancelled while the start times were read")
    fs.mappedRead(path, headers = true) # (tests: the next pages come late)
  result = @[]
  var decoder = StartDecoder()
  try:
    var column = VendorColumnInt()
    try:
      var asked = 0'i64
      # The open or exclusive re-read job owns the mapped file.
      {.cast(gcsafe).}:
        column = file.vendorColumnInt(registry, FirstSampleTimeField, proc (): bool =
          goesOn(asked * ColumnStep)
          inc asked
          false)
    except ValueError:
      discard # The column's field is chosen from the first record's maps.
    if column.values.len > 0 and not column.mixed:
      result = move column.values
      for us in result.mitems: us = decoder.startUs(column.unit, us)
    else:
      # A later record can be the first to have the field or can use another unit.
      result = newSeq[int64](file.len)
      for i, us in result.mpairs:
        if i mod TraceStep == 0: goesOn(i)
        us = decoder.startUs(file.vendorTrace(i, registry))
  except SegTruncatedError, IOError, OSError:
    result = @[]

proc segmented(keys: openArray[TraceKeys]; starts: openArray[int64]): bool =
  var first: Table[(StationPlace, uint8), int64]
  result = false
  for i, us in starts:
    if us >= 0:
      let station = stationPlace(keys[i])
      if station.how < 2:
        if first.mgetOrPut((station, keys[i].component), us) != us:
          return true

proc setStart(k: var TraceKeys; us: int64): bool =
  ## Gives `k` the start `us`, or none for -1. True when that changed its clock.
  let (first, origin) = (k.firstSampleUs, k.timeOrigin)
  if us < 0: k.time = NaN
  else:
    k.time = toPosixSeconds(us)
    k.noteRecordedTime(toFirstSample, us)
  result = k.firstSampleUs != first or k.timeOrigin != origin

proc takeOwnStarts*(file: var SeismicFile; registry: VendorRegistry;
    progress: Progress = nil): bool =
  ## Sets the stored clocks of disk SEG-D records with two distinct starts for one
  ## receiver and component, and returns whether one changed (`keysRevision` is the caller's
  ## to raise). The vendor clock is the first sample's UTC microsecond instant.
  ## Missing clocks in those records become NaN. Requires the file's stored trace keys.
  ## `progress` gets the traces read and the file's, before every 4096 (256 where the records'
  ## maps differ). When it returns false `SegCancelledError` is raised and no key has changed.
  ## Header bytes that cannot be read leave the keys as they are.
  result = false
  if file.kind == skSegd and not file.inMemory:
    if startFieldDeclared(file, registry):
      let starts = readStarts(file, registry, progress)
      var first = 0
      while first < starts.len:
        let record = file.index.entries[first].record
        var last = first
        while last + 1 < starts.len and file.index.entries[last + 1].record == record:
          inc last
        if last > first:
          if segmented(file.index.keys.toOpenArray(first, last), starts.toOpenArray(first, last)):
            for i in first..last:
              if file.mindex.keys[i].setStart(starts[i]): result = true
        first = last + 1
