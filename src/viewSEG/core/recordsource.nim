## The one source of a SEG-D record written from trace keys.
##
## A SEG-D shot record states its source once, in the general header, and the writer
## refuses a record whose traces state two. The seismic traces decide which it is. An
## auxiliary trace keeps the source of its own headers when a survey is joined, so its
## keys can state another one: `withRecordSource` gives such a trace the source of its
## record's seismic traces, in the keys handed to the writer only.

import std/[math, options]
import parseSEG

type
  RecordSources* = object
    ## Finds the source of a record for its auxiliary traces. The traces searched last are
    ## remembered, so the auxiliary traces of one record share one search.
    len: int
    keysAt: proc (trace: int): TraceKeys
    leftOut: proc (trace: int): bool
    searched: Slice[int] ## traces of one record, looked at already
    source: Option[TraceKeys] ## the seismic trace found among them

func statesStation(k: TraceKeys): bool {.inline.} =
  ## A line and a point that are both 0 are unknown, as for the writer.
  not (k.srcLine.isNaN and k.srcPoint.isNaN) and not (k.srcLine == 0 and k.srcPoint == 0)

func statesSource(k: TraceKeys): bool {.inline.} =
  k.hasSourceXY or k.statesStation

proc initRecordSources*(len: int; keysAt: proc (trace: int): TraceKeys;
    leftOut: proc (trace: int): bool = nil): RecordSources =
  ## For a file of `len` traces whose keys, as they are to be written, `keysAt` gives.
  ## A seismic trace for which `leftOut` is true is not written and gives no source.
  RecordSources(len: len, keysAt: keysAt, leftOut: leftOut, searched: 0 .. -1)

proc search(r: var RecordSources; trace: int; record: float64) =
  ## Looks for a seismic trace that states a source, from `trace` to the end of its record,
  ## then back to the record's start. A record is a run of traces with one record number.
  r.searched = trace .. trace
  r.source = none(TraceKeys)
  for step in [1, -1]:
    var t = trace + step
    while r.source.isNone and t in 0 ..< r.len:
      let k = r.keysAt(t)
      if k.record != record: break
      if step > 0: r.searched.b = t else: r.searched.a = t
      if k.isSeismic and k.statesSource and (r.leftOut == nil or not r.leftOut(t)):
        r.source = some(k)
      t += step

proc withRecordSource*(r: var RecordSources; trace: int; keys: TraceKeys): TraceKeys =
  ## `keys`, those of trace `trace`, as a SEG-D record takes them. When the trace is
  ## auxiliary and states a source, its source line, point, index, position and elevation are
  ## those of a seismic trace of its record. A seismic trace, an auxiliary trace that states
  ## no source, and one whose record has no seismic trace with a source are unchanged. Two
  ## seismic traces with different sources are left for the writer to refuse.
  result = keys
  if not keys.isSeismic and keys.statesSource:
    if trace notin r.searched: r.search(trace, keys.record)
    if r.source.isSome:
      let seismic = r.source.get
      result.srcLine = seismic.srcLine
      result.srcPoint = seismic.srcPoint
      result.srcIndex = seismic.srcIndex
      result.srcX = seismic.srcX
      result.srcY = seismic.srcY
      result.srcZ = seismic.srcZ
