## The runner's memory limit (tests/tester.nim): whether a job may start beside
## those going, and how many C compilers the one compile of all tests gets.
## The limits use a valid `MemAvailable` reading from `/proc/meminfo`.

import std/[math, monotimes, options, parseutils, strutils, times]

const
  MinGbVar* = "NIM_DEV_MIN_GB" ## environment variable: the GB to leave available
  DefaultMinGb = 6.0
  GbPerCompiler = 0.75
  KbPerGb = 1024 * 1024
  AvailableKey = "MemAvailable:"
  ReadEvery = initDuration(seconds = 1)

type MemoryGate* = object
  ## Keeps one runner's cached memory reading, wait count and peak job count.
  path: string
  minGb: float
  readAt: Option[MonoTime]
  available: Option[int64] ## kB, as last read
  holding: bool            ## a job is waiting for memory
  waits: int               ## times a job began to wait
  most: int                ## the most jobs going at once

func availableKb*(meminfo: string): Option[int64] =
  ## Reads the kB from `MemAvailable:` in `/proc/meminfo` text.
  ## Returns none if the reading is missing, invalid or out of range.
  result = none(int64)
  for line in meminfo.splitLines:
    if line.startsWith(AvailableKey):
      var kb: BiggestInt
      let at = AvailableKey.len + line.skipWhitespace(AvailableKey.len)
      try:
        if line.parseBiggestInt(kb, at) > 0:
          return some(int64(kb))
      except ValueError:
        discard

func minGb*(value: string): float =
  ## `value` as a number of GB; 6 when it is empty or no number.
  result = DefaultMinGb
  var gb = 0.0
  if value.len > 0:
    if value.parseFloat(gb) == value.len:
      if not gb.isNaN:
        result = gb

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
  ## Allows the first job regardless of memory. Allows another job if enough
  ## memory is available or the reading is unknown. Counts the first refusal
  ## in each series as a wait.
  if going == 0:
    result = true
  else:
    g.refresh(now)
    result = g.available.isNone or g.available.get.float >= g.minGb * KbPerGb
  if not result and not g.holding:
    inc g.waits
  g.holding = not result

proc recordStart*(g: var MemoryGate; going: Positive) =
  ## Records the number of jobs running after a successful start.
  g.most = max(g.most, going)

func compileJobs*(available: Option[int64]; minGb: float; most: Positive): int =
  ## The C compilers one compile may run at once: as many as fit the memory
  ## available beyond the minimum, at 3/4 GB each, at least 2 and at most
  ## `most`. Uses `most` when it is below 2 or `available` kB is unknown.
  if available.isNone:
    result = most
  else:
    let fit = (available.get.float / KbPerGb - minGb) / GbPerCompiler
    result = int(clamp(fit, min(2, most).float, most.float))

proc compileJobs*(g: var MemoryGate; most: Positive; now = getMonoTime()): int =
  ## Refreshes the cached memory reading as needed and computes the compiler limit.
  g.refresh(now)
  compileJobs(g.available, g.minGb, most)

func waitNote*(g: MemoryGate): string =
  ## One line on the waiting for memory; "" when no job had to wait.
  if g.waits == 0:
    ""
  else:
    "waited for memory " & $g.waits & (if g.waits == 1: " time" else: " times") &
      ", up to " & $g.most & (if g.most == 1: " job" else: " jobs") & " at once"
