## The recording time of a trace without one in a SEG-D record written from trace keys.
##
## SEG-D has no word for an unknown start: the writer gives such a trace the time of its
## record's first trace, or refuses the record when that one has none either.
## `withRecordStart` puts the record's time into the keys handed to the writer and counts
## the traces it did so for, so that the result can say it (`undatedLine`).

import std/[math, options, tables]
import parseSEG
import parseSEG/model/traceindex
from ./recordtime import shotTime
from ./shotlog/cellnumbers import toPosixSeconds
from ./unknownstart import readHeaderKeys
import filesystem

type RecordStarts* = object
  ## Finds the time of a record for its traces without a start of their own. The stored keys
  ## are walked once, when the first such trace is met.
  file: ptr SeismicFile
  walked: bool
  zeroUs: Table[uint64, int64]
    ## By record number, its time zero, UTC microseconds. The number's bits: a NaN is never
    ## equal to itself, and each trace without a number would add an entry.
  firstUs: Option[int64] ## the first time zero in the file
  undated*: int ## traces given their record's time so far

const
  # General Header #1 has a two-digit year, 1950 to 2049.
  SegdTimeMin = -631_152_000.0  ## 1950-01-01 UTC
  SegdTimeEnd = 2_524_608_000.0 ## 2050-01-01 UTC: the first instant that does not fit

proc initRecordStarts*(file: ptr SeismicFile): RecordStarts =
  ## For `file`, which stays open, with its keys, as long as this is used.
  RecordStarts(file: file)

func timeZeroUs(k: TraceKeys): Option[int64] =
  ## The time zero SEG-D can hold for the trace; none for an unknown time and one outside
  ## 1950 to 2049.
  if k.time >= SegdTimeMin and k.time < SegdTimeEnd: some(int64(round(k.shotTime * 1e6)))
  else: none(int64)

proc walk(r: var RecordStarts) =
  r.walked = true
  for i in 0 ..< r.file[].len:
    let k = r.file[].traceKeys(i)
    let us = k.timeZeroUs
    if us.isSome:
      if r.firstUs.isNone: r.firstUs = us
      let held = addr r.zeroUs.mgetOrPut(cast[uint64](k.record), us.get)
      held[] = min(held[], us.get)

proc headerZeroUs(file: ptr SeismicFile; trace: int): Option[int64] =
  if not file[].inMemory: fs.mappedRead(file[].path, headers = true)
  var own: array[1, TraceKeys]
  file[].readHeaderKeys([trace], own)
  own[0].timeZeroUs

proc withRecordStart*(r: var RecordStarts; trace: int; keys: TraceKeys): TraceKeys =
  ## `keys`, those of trace `trace`, as a SEG-D record takes them. A trace whose time is
  ## unknown, or outside the years SEG-D holds (1950 to 2049), gets its record's: the
  ## earliest known time zero of the record's traces in the file, those not written
  ## included, else the one of the trace's own headers, else the first in the file. Its
  ## delay stays. Raises `ValueError` when there is none of them.
  result = keys
  if keys.timeZeroUs.isNone:
    if not r.walked: r.walk()
    let record = cast[uint64](keys.record)
    if record notin r.zeroUs:
      var us = headerZeroUs(r.file, trace)
      if us.isNone: us = r.firstUs
      if us.isNone:
        raise newException(ValueError,
          "SEG-D cannot be written: no trace of the file has a recording time.")
      r.zeroUs[record] = us.get
    let us = r.zeroUs[record]
    result.time = toPosixSeconds(us)
    result.noteRecordedTime(toRecordTimeZero, us)
    inc r.undated

func undatedLine*(count: int): string =
  ## What a written SEG-D says of the `count` (at least 1) traces given their record's time.
  if count == 1: "1 trace has no start time of its own: SEG-D gives it the record's."
  else: $count & " traces have no start time of their own: SEG-D gives them the record's."
