## The runner's memory limit (tests/tester.nim): whether a job may start beside
## those going, and how many C compilers the one compile of all tests gets.
## Both go by `MemAvailable` of `/proc/meminfo`; where that file or line is not
## there (Windows), nothing is limited.

import std/[math, monotimes, options, parseutils, strutils, times]

const
  MinGbVar* = "NIM_DEV_MIN_GB" ## environment variable: the GB to leave available
  DefaultMinGb = 6.0
  GbPerCompiler = 0.75
  KbPerGb = 1024 * 1024
  AvailableKey = "MemAvailable:"
  ReadEvery = initDuration(seconds = 1)

type MemoryGate* = object
  path: string
  minGb: float
  readAt: Option[MonoTime]
  available: Option[int64] ## kB, as last read
  holding: bool            ## a job is waiting for memory
  waits: int               ## times a job began to wait
  most: int                ## the most jobs going at once

func availableKb*(meminfo: string): Option[int64] =
  ## The kB of the `MemAvailable:` line of the text of `/proc/meminfo`; none
  ## without that line, or without a number on it.
  result = none(int64)
  for line in meminfo.splitLines:
    if line.startsWith(AvailableKey):
      var kb: BiggestInt
      let at = AvailableKey.len + line.skipWhitespace(AvailableKey.len)
      if line.parseBiggestInt(kb, at) > 0:
        return some(int64(kb))

func minGb*(value: string): float =
  ## `value` as a number of GB; 6 when it is empty or no number.
  var gb = 0.0
  if value.len > 0 and value.parseFloat(gb) == value.len and not gb.isNaN:
    result = gb
  else:
    result = DefaultMinGb

func initMemoryGate*(minGb: float; path = "/proc/meminfo"): MemoryGate =
  ## A gate that keeps `minGb` GB of the memory `path` reports available.
  MemoryGate(path: path, minGb: minGb)

proc refresh(g: var MemoryGate; now: MonoTime) =
  ## Reads the file, unless it was read less than a second before `now`.
  if g.readAt.isNone or now - g.readAt.get >= ReadEvery:
    g.readAt = some(now)
    try:
      g.available = availableKb(readFile(g.path))
    except IOError:
      g.available = none(int64)

proc mayStart*(g: var MemoryGate; going: Natural; now = getMonoTime()): bool =
  ## Whether a job may start while `going` others run. With none going it
  ## always may; beside others, not while less than the minimum is available.
  ## A `true` is taken as a start, and the first `false` after one as a wait
  ## (`waitNote`).
  if going == 0:
    result = true
  else:
    g.refresh(now)
    result = g.available.isNone or g.available.get.float >= g.minGb * KbPerGb
  if result:
    g.most = max(g.most, going + 1)
  elif not g.holding:
    inc g.waits
  g.holding = not result

proc compileJobs*(g: var MemoryGate; most: Positive; now = getMonoTime()): int =
  ## The C compilers one compile may run at once: as many as fit the memory
  ## available beyond the minimum, at 3/4 GB each, at least 2 and at most
  ## `most`. It is `most` when that is below 2 or the memory is not known.
  g.refresh(now)
  if g.available.isNone:
    result = most
  else:
    let fit = (g.available.get.float / KbPerGb - g.minGb) / GbPerCompiler
    result = int(clamp(fit, min(2, most).float, most.float))

func waitNote*(g: MemoryGate): string =
  ## One line on the waiting for memory; "" when no job had to wait.
  if g.waits == 0:
    ""
  else:
    "waited for memory " & $g.waits & (if g.waits == 1: " time" else: " times") &
      ", up to " & $g.most & (if g.most == 1: " job" else: " jobs") & " at once"
