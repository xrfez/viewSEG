## Puts vendor segment clocks into the trace keys of a continuous SEG-D record.

import std/[parseutils, tables]
import parseSEG
from parseSEG/model/traceindex import mindex
from ./segmentclock import FirstSampleTimeField, UnitGps, UnitUtc, startFieldDeclared, stationPlace
from ./shotlog/cellnumbers import toPosixSeconds
from ./traceorder import StationPlace
from ./vendormaps import vendorTrace

const MaxUtcUs = 7_258_118_400_000_000'i64 # Same 2200-01-01 limit as the slice clock.

type GpsHour = object
  first, last, offset: int64
  crossesLeap: bool

proc utcFromGps(raw: int64; hour: var GpsHour): int64 =
  if raw >= MaxUtcUs: return gpsUsToUtcUs(raw)
  if raw < hour.first or raw > hour.last:
    # Leap entries are on distinct UTC dates, so at most one can affect a GPS hour.
    # Reuse the conversion only if the offsets at both ends agree.
    const HourUs = 3_600_000_000'i64
    let first = raw div HourUs * HourUs
    let last = first + HourUs - 1
    let offset = gpsUsToUtcUs(first) - first
    hour = GpsHour(first: first, last: last, offset: offset,
      crossesLeap: gpsUsToUtcUs(last) - last != offset)
  if hour.crossesLeap: gpsUsToUtcUs(raw)
  else: raw + hour.offset

proc startUs(raw: int64; unit: string; hour: var GpsHour): int64 =
  result = 0
  if raw > 0:
    let us = case unit
      of UnitGps: utcFromGps(raw, hour)
      of UnitUtc: raw
      else: 0'i64
    if us > 0 and us < MaxUtcUs: result = us

proc readStarts(file: SeismicFile; registry: VendorRegistry;
    check: proc () {.gcsafe.}): seq[int64] =
  result = @[]
  var column = VendorColumnInt()
  try:
    # The open or exclusive re-read job owns the mapped file.
    {.cast(gcsafe).}:
      column = file.vendorColumnInt(registry, FirstSampleTimeField, proc (): bool =
        if check != nil: check()
        false)
  except ValueError:
    # The column's field is chosen from the first record's maps.
    discard
  except SegTruncatedError, IOError, OSError:
    return
  var hour: GpsHour
  if column.values.len > 0 and not column.mixed:
    result = move column.values
    for us in result.mitems:
      us = startUs(us, column.unit, hour)
  else:
    # A later record can be the first to have the field or can use another unit.
    result = newSeq[int64](file.len)
    for i, us in result.mpairs:
      if check != nil and i mod 256 == 0: check()
      for b in file.vendorTrace(i, registry).blocks:
        for field in b.fields:
          if field.name == FirstSampleTimeField and us == 0:
            var raw = 0'i64
            try:
              let used = parseBiggestInt(field.value, raw)
              if used > 0 and used == field.value.len:
                us = startUs(raw, field.unit, hour)
            except ValueError:
              discard # A numeric-looking vendor string can exceed int64.

proc segmented(keys: openArray[TraceKeys]; starts: openArray[int64]): bool =
  var first: Table[(StationPlace, uint8), int64]
  result = false
  for i, us in starts:
    if us != 0:
      let station = stationPlace(keys[i])
      if station.how < 2:
        if first.mgetOrPut((station, keys[i].component), us) != us:
          return true

proc takeOwnStarts*(file: var SeismicFile; registry: VendorRegistry;
    check: proc () {.gcsafe.} = nil) =
  ## Sets the stored clocks of disk SEG-D records with two distinct starts for one
  ## receiver and component. The vendor clock is the first sample's UTC microsecond instant.
  ## Missing clocks in those records become NaN. Requires the file's stored trace keys.
  ## Calls `check` periodically while reading the vendor clocks when supplied.
  if file.kind == skSegd and not file.inMemory:
    if startFieldDeclared(file, registry):
      let starts = readStarts(file, registry, check)
      var first = 0
      while first < starts.len:
        let record = file.index.entries[first].record
        var last = first
        while last + 1 < starts.len and file.index.entries[last + 1].record == record:
          inc last
        if last > first:
          if segmented(file.index.keys.toOpenArray(first, last), starts.toOpenArray(first, last)):
            for i in first..last:
              let us = starts[i]
              if us == 0:
                file.mindex.keys[i].time = NaN
              else:
                file.mindex.keys[i].time = toPosixSeconds(us)
                file.mindex.keys[i].noteRecordedTime(toFirstSample, us)
        first = last + 1
