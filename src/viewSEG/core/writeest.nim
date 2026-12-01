## How a byte count is said, and the folder a destination file is written in.
##
## `sizeWords` is the one formatter ("1.5 GB"). The slice window uses it for
## the size it already shows.

import std/[math, os, strutils]

func sizeWords*(bytes: int64): string =
  ## Decimal units, one place: "1.5 GB", "1.5 MB", or at least "0.1 kB".
  let b = float64(bytes)
  if b >= 1e9: formatFloat(b / 1e9, ffDecimal, 1) & " GB"
  elif b >= 1e6: formatFloat(b / 1e6, ffDecimal, 1) & " MB"
  else: formatFloat(max(b / 1e3, 0.1), ffDecimal, 1) & " kB"

func writeFolder*(path: string): string =
  ## The folder a destination file is written in. "." when `path` names none.
  let p = path.parentDir
  if p.len == 0: "." else: p
