## How many of a word, and whether a number is finite and above zero. Writers
## stay in `core/state`.

import std/math

func plural*(n: int; word: string): string =
  ## How many of `word`, with the count: "1 trace", "3 traces".
  $n & " " & word & (if n == 1: "" else: "s")

func usable*(x: float64): bool {.inline.} =
  ## Whether `x` is finite and above zero.
  x > 0 and x < Inf
