## Sizes read through `fs`, for a write the command does not already size.
##
## A copy is the file's size. A stored reference is samples times 4 (the
## figure a job already holds; this reads nothing for that). A slice is
## `estimateBytes`, the same figure the slice job writes against. Unknown
## says unknown. This is not a second slice formula.
##
## The UI thread must not call a copy's `sizedWrite`: that stats the file.

import cutgather, filesystem, writeest

type
  SizedKind* = enum
    ## Which cheap figure `sizedWrite` reads.
    skCopy      ## the file's size, through `fs`
    skReference ## samples times 4
    skSlice     ## `estimateBytes`
    skUnknown   ## not known

proc sizedWrite*(kind: SizedKind; folder: string; source = ""; samples = -1;
    opts = CutOptions(); shots = 0; components = 0; samplesPer = 0;
    station = false; sourceXY = false; receiverXY = false; upper = false): WriteEstimate =
  ## The figure for `kind`. A copy that cannot be read, and `skUnknown`, are
  ## unknown. A slice matches `estimateBytes` for the same arguments.
  result.folder = folder
  result.files = if kind == skUnknown: 0 else: 1
  case kind
  of skCopy:
    try:
      let n = fs.getFileSize(source)
      if n < 0:
        result.bytes = -1
        result.figure = fgUnknown
      else:
        result.bytes = n
        result.figure = fgExact
    except OSError:
      result.bytes = -1
      result.figure = fgUnknown
  of skReference:
    result.bytes = referenceBytes(samples)
    result.figure = if result.bytes < 0: fgUnknown else: fgExact
  of skSlice:
    result.bytes = estimateBytes(opts, shots, components, samplesPer, station,
      sourceXY, receiverXY)
    result.figure = if upper: fgUpper else: fgExact
  of skUnknown:
    result.bytes = -1
    result.figure = fgUnknown
