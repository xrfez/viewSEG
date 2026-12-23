## A trace with an unknown start delay uses the same time axis as a trace
## starting at zero. The session keeps the affected file indices separately.

from std/math import isNaN
from parseSEG import SeismicFile, TraceKeys, ensureKeys, headerKeysInto, traceKeysInto
from parseSEG/model/traceindex import mindex

func useStart(k: var TraceKeys): bool {.inline.} =
  # True when the trace needed the fallback.
  result = k.t0Ms.isNaN
  if result: k.t0Ms = 0

proc takeStarts*(file: var SeismicFile): seq[int] =
  ## Prepares the stored keys of a newly opened file and returns the zero-based
  ## indices of the traces whose delay was unknown, in file order.
  file.ensureKeys()
  result = @[]
  for i, k in file.mindex.keys.mpairs:
    if k.useStart(): result.add(i)

func useStarts*(keys: var openArray[TraceKeys]) =
  ## Replaces unknown start delays in newly decoded keys with zero milliseconds.
  for k in keys.mitems: discard k.useStart()

proc prepareKeys*(file: var SeismicFile) =
  ## Makes missing keys and applies the start rule to the stored keys.
  file.ensureKeys()
  file.mindex.keys.useStarts()

proc readTraceKeys*(file: SeismicFile; traces: Slice[int];
    keys: var openArray[TraceKeys]) =
  ## Reads stored or on-demand keys as in `traceKeysInto`, with unknown starts at zero.
  file.traceKeysInto(traces, keys)
  keys.useStarts()

proc readHeaderKeys*(file: SeismicFile; traces: Slice[int];
    keys: var openArray[TraceKeys]) =
  ## Decodes the original headers as in `headerKeysInto`, with unknown starts at zero.
  file.headerKeysInto(traces, keys)
  keys.useStarts()

proc readTraceKeys*(file: SeismicFile; traces: openArray[int];
    keys: var openArray[TraceKeys]) =
  ## Reads stored or on-demand keys as in `traceKeysInto`, with unknown starts at zero.
  file.traceKeysInto(traces, keys)
  keys.useStarts()

proc readHeaderKeys*(file: SeismicFile; traces: openArray[int];
    keys: var openArray[TraceKeys]) =
  ## Decodes the original headers as in `headerKeysInto`, with unknown starts at zero.
  file.headerKeysInto(traces, keys)
  keys.useStarts()
