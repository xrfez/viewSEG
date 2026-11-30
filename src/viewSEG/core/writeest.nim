## A write's size, said before anything is created, and the free-space refusal.
##
## `WriteEstimate` is the figure: bytes, the folder, the file count, and whether
## the figure is exact, an upper bound or unknown. `overSpace` refuses when the
## figure plus 5% is more than the drive has free. An unknown figure is not
## refused, and a free space that could not be read (below 0) is not a refusal.
##
## The number comes from `driveFree`, set once by the program from
## `platform/diskspace` (`ui/imgui/app` `run`) before any job. Nil means the
## check is off. `core` does not import `platform`. A job asks, on its own
## thread; the UI thread does not.
##
## `sizeWords` is the one formatter ("1.5 GB"). The refusal sentence already
## says "about", so this does not.

import std/[math, options, os, strutils]

export options

type
  Figure* = enum
    ## Whether a write's size is known.
    fgExact   ## the bytes that will be written
    fgUpper   ## no more than this
    fgUnknown ## not known; said as unknown, and not a reason to refuse

  WriteEstimate* = object
    ## What a write would take, before anything is created.
    bytes*: int64 ## the figure; below 0 when unknown
    folder*: string
    files*: int
    figure*: Figure

  WriteFacts* = object
    ## A size a caller already holds. None means the command does not carry it.
    copyBytes*: Option[int64]  ## a copy: the file's size
    samples*: Option[int]      ## a stored reference: samples times 4
    sliceBytes*: Option[int64] ## a slice: the figure `estimateBytes` already made
    sliceUpper*: bool          ## the slice figure is an upper bound
    folder*: string            ## set when the command does not name the folder
    files*: Option[int]

  DriveFree* = proc (folder: string): int64 {.nimcall, gcsafe, raises: [].}
    ## Free bytes a caller may use on the drive `folder` is on. Below 0 when
    ## it cannot be read. Must not be called on the UI thread.

const SpaceSlack* = 20
  ## The figure is compared as bytes + bytes div SpaceSlack (5% over).

var drive: DriveFree = nil

proc setDriveFree*(p: DriveFree) =
  ## The free-space reader, set once before jobs run. Nil turns the check off.
  drive = p

proc driveFree*(folder: string): int64 =
  ## What `setDriveFree` installed. Below 0 when none is installed.
  if drive.isNil: -1 else: drive(folder)

func referenceBytes*(samples: int): int64 =
  ## A stored reference: each sample is 4 bytes. Below 0 when `samples` is.
  if samples < 0: -1 else: int64(samples) * 4

func sizeWords*(bytes: int64): string =
  ## Decimal units, one place: "1.5 GB", "1.5 MB", or at least "0.1 kB".
  let b = float64(bytes)
  if b >= 1e9: formatFloat(b / 1e9, ffDecimal, 1) & " GB"
  elif b >= 1e6: formatFloat(b / 1e6, ffDecimal, 1) & " MB"
  else: formatFloat(max(b / 1e3, 0.1), ffDecimal, 1) & " kB"

func figureWords*(figure: Figure): string =
  ## How a figure is said: "exact", "an upper bound" or "unknown".
  case figure
  of fgExact: "exact"
  of fgUpper: "an upper bound"
  of fgUnknown: "unknown"

func estimateWords*(est: WriteEstimate): string =
  ## The figure in words. Unknown is "unknown", not a size.
  if est.figure == fgUnknown: "unknown"
  else: sizeWords(est.bytes) & " (" & figureWords(est.figure) & ")"

func overFree*(est: WriteEstimate; free: int64): bool =
  ## Whether `est` plus 5% is more than `free`. Unknown, a missing figure and
  ## a free space that could not be read are not over.
  if est.figure == fgUnknown or est.bytes < 0 or free < 0: return false
  est.bytes + est.bytes div SpaceSlack > free

func overSpaceSentence*(est: WriteEstimate; free: int64): string =
  ## The refusal, with the sizes in `sizeWords`. `free` is bytes, not words.
  "Not done: it needs about " & sizeWords(est.bytes) & " and the drive has " &
    sizeWords(free) & " free."

proc overSpace*(folder: string; est: WriteEstimate): string =
  ## The refusal when `est` plus 5% exceeds the free space of `folder`. ""
  ## when it does not, or when the figure or the free space is not known.
  ## Asks the drive only when the figure is known. Not for the UI thread.
  if est.figure == fgUnknown or est.bytes < 0: return ""
  let free = driveFree(folder)
  if not overFree(est, free): return ""
  overSpaceSentence(est, free)

func writeFolder*(path: string): string =
  ## The folder a destination file is written in. "." when `path` names none.
  let p = path.parentDir
  if p.len == 0: "." else: p
