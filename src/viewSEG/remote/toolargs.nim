## What the tools share (`remote/tools`): reading a call's arguments, the
## screenshot targets and the answer that refuses a call.

import std/[json, strutils]
import protocol

const
  ShotTargets* = ["window", "plot", "seismic", "aux", "aux plot", "map", "files", "records",
    "headers", "messages",
    "jobs", "toolbar", "statusbar", "spectrum", "fft", "compare"]
    ## what `screenshot` takes a picture of: the whole window, the Seismic
    ## window's picture of the traces alone ("aux plot": the Aux window's), or one window
    ## ("aux" the Aux window, "spectrum" the
    ## live spectrum panel, "fft" the FFT window opened last; "fft 2" names
    ## FFT window 2, "new plot 3" the analysis window 3)

# ------------------------------------------------------------ helpers --

func isShotTarget*(t: string): bool =
  ## Whether `screenshot` can take `t`: one of `ShotTargets`, or "fft N",
  ## FFT window N.
  if t in ShotTargets: return true
  for (prefix, longest) in [("fft ", 8), ("new plot ", 13)]:
    if t.len in prefix.len + 1 .. longest and t.startsWith(prefix) and
        t[prefix.len] in {'1' .. '9'}:
      for c in t.substr(prefix.len):
        if c notin Digits: return false
      return true
  false

proc args*(text: string; n: var JsonNode): string =
  ## Parses a call's arguments into `n`; "" when they are a JSON object.
  result = parseBounded(text, n)
  if result.len == 0 and n.kind != JObject: result = "the arguments are an object"

proc intArg*(n: JsonNode; key: string; default, lo, hi: int; problems: var seq[string]): int =
  ## The integer `n[key]` within `lo .. hi`, `default` when not given.
  result = default
  let v = n.getOrDefault(key)
  if v != nil:
    if v.kind != JInt: problems.add key & ": an integer"
    elif v.num < lo or v.num > hi: problems.add key & ": from " & $lo & " to " & $hi
    else: result = int(v.num)

proc refused*(problems: openArray[string]): string =
  textResult("refused: " & problems.join("; "), isError = true)

func clipped*(xs: openArray[int]; limit: int): JsonNode =
  ## The first `limit` of `xs` as a JSON array.
  result = newJArray()
  for i in 0 ..< min(xs.len, limit): result.add newJInt(xs[i])
