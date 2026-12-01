## A write's size, said before anything is created, and the free-space refusal.
##
## `WriteEstimate` is the figure: bytes, the folder, the file count, and whether
## the figure is exact, about (a known error either way), an upper bound or
## unknown. A write is refused only when even the smallest size its figure
## allows does not fit. Exact: when the bytes exceed what is free, and the
## sentence says "needs", not "about". About: when the low end (the bytes minus
## the error) exceeds what is free. An upper bound and an unknown figure are
## never refused. Free space that is not known (below 0, or 0, which a share
## may report while it can still be written) is not a refusal. The sentence
## names the folder.
##
## The number comes from `driveFree`, set once by the program from
## `platform/diskspace` (`ui/imgui/app` `run`) before any job. Nil means the
## check is off. `core` does not import `platform`. A job asks, on its own
## thread; the UI thread does not.
##
## `sizeWords` is the one formatter ("1.5 GB"). It does not say "about": the
## refusal sentence does, and only for an about figure.

import std/[math, options, os, strutils]

export options

type
  Figure* = enum
    ## How sure a write's size is. The kind is what a refusal may use: an exact
    ## figure has no error a caller could apply.
    fgExact ## the bytes that will be written
    fgAbout ## within `eitherWay` either way
    fgUpper ## no more than this; the real size may be smaller
    fgUnknown ## not known; said as unknown, and not a reason to refuse

  WriteEstimate* = object
    ## What a write would take, before anything is created.
    bytes*: int64     ## the figure; below 0 when unknown
    folder*: string
    files*: int
    case figure*: Figure
    of fgExact, fgUpper, fgUnknown:
      discard
    of fgAbout:
      eitherWay*: int ## `bytes div eitherWay` is the error either way; 20 is 5%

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

var drive: DriveFree = nil

proc setDriveFree*(p: DriveFree) =
  ## The free-space reader, set once before jobs run. Nil turns the check off.
  drive = p

proc driveInstalled*(): bool =
  ## Whether a free-space reader is installed. Does not call it.
  not drive.isNil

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
  ## How a figure is said: "exact", "about", "an upper bound" or "unknown".
  case figure
  of fgExact: "exact"
  of fgAbout: "about"
  of fgUpper: "an upper bound"
  of fgUnknown: "unknown"

func estimateWords*(est: WriteEstimate): string =
  ## The figure in words. Unknown is "unknown", not a size.
  if est.figure == fgUnknown: "unknown"
  else: sizeWords(est.bytes) & " (" & figureWords(est.figure) & ")"

func overFree*(est: WriteEstimate; free: int64): bool =
  ## Whether even the smallest size `est` allows exceeds `free`. An upper
  ## bound may be smaller, and an unknown figure is not known, so neither is
  ## over. A missing figure is not over. Free space that is not known (below
  ## 0, or 0) is not over.
  if free <= 0 or est.bytes < 0: return false
  case est.figure
  of fgExact: est.bytes > free
  of fgAbout:
    assert est.eitherWay > 0
    let low = est.bytes - est.bytes div est.eitherWay
    low > free
  of fgUpper, fgUnknown: false

func overSpaceSentence*(est: WriteEstimate; free: int64): string =
  ## The refusal, with the sizes in `sizeWords`. An exact figure says "needs";
  ## an about figure says "needs about". The folder is named. `free` is bytes.
  let verb = if est.figure == fgAbout: "needs about " else: "needs "
  let where = if est.folder.len > 0: est.folder else: "."
  "Not done: it " & verb & sizeWords(est.bytes) & " and the folder " & where &
    " has " & sizeWords(free) & " free."

proc overSpace*(folder: string; est: WriteEstimate): string =
  ## The refusal when even the smallest size `est` allows exceeds the free
  ## space of `folder`. "" when it does not, or when the figure or the free
  ## space is not known, or when the figure is only an upper bound. Asks the
  ## drive only when a refusal is possible. Not for the UI thread. The
  ## sentence names `folder`.
  if est.figure in {fgUnknown, fgUpper} or est.bytes < 0: return ""
  let free = driveFree(folder)
  if not overFree(est, free): return ""
  var said = est
  said.folder = folder
  overSpaceSentence(said, free)

func writeFolder*(path: string): string =
  ## The folder a destination file is written in. "." when `path` names none.
  let p = path.parentDir
  if p.len == 0: "." else: p
