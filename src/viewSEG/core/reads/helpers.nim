## How many of a word, whether a number is finite and above zero, a time in words, and what
## of the survey files named to a join is on the map. Writers stay in `core/state`.

import std/importutils
import std/[math, os, strutils, times]
import ../[appstate, join, stationindex, survey]

privateAccess(AppState)
func plural*(n: int; word: string): string =
  ## How many of `word`, with the count: "1 trace", "3 traces".
  $n & " " & word & (if n == 1: "" else: "s")

func usable*(x: float64): bool {.inline.} =
  ## Whether `x` is finite and above zero.
  x > 0 and x < Inf

const FirstCalendarSecond = -62_135_596_800.0 ## 0001-01-01 00:00:00 UTC

proc utcWords*(t: float64): string {.raises: [].} =
  ## A POSIX time as "2026-03-01 12:00:00 UTC". A time before the year 1, beyond
  ## `MaxKeptTime` or not a number is said in seconds ("1e+300 s, not a calendar time").
  if t >= FirstCalendarSecond and t <= MaxKeptTime:
    fromUnix(int64(floor(t))).utc.format("yyyy-MM-dd HH:mm:ss") & " UTC"
  else: $t & " s, not a calendar time"

proc onTheMap*(state: AppState; files: openArray[JoinFile]): string =
  ## What of the survey files `files` is on the map now, in a sentence.
  var counts: array[PointRole, int]
  var names, tables: seq[string]
  for f in files:
    if f.kind == jkCsv: tables.add f.path.extractFilename
    else:
      let i = state.survey.layers.findFile(f.path)
      if i >= 0:
        names.add f.path.extractFilename
        for r in PointRole: counts[r] += state.survey.layers.layers[i].points[r].len
  result = if names.len == 0: "No point of the survey files is on the map."
    else: "On the map: " & plural(counts[prSource], "source point") & " and " &
      plural(counts[prReceiver], "receiver point") & " (" & names.join(", ") & ")."
  if tables.len > 0:
    result.add " " & (if tables.len == 1: "The CSV table " else: "The CSV tables ") &
      tables.join(", ") & (if tables.len == 1: " is" else: " are") & " matched to the " &
      "traces but not drawn on the map yet."
