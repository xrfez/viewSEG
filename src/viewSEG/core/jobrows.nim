## Rows of the job database: what a shot-log row's status cell means.
from std/strutils import cmpIgnoreCase

func shotValid*(cell: string; hasStatusColumn: bool): bool =
  ## Whether a shot-log row is valid. `cell` is the row's status text, already
  ## stripped. With no status column (`hasStatusColumn` false) every row is
  ## valid. Otherwise, ASCII case-insensitively, `1`, `good` and a blank cell
  ## are valid; `0`, `void`, `bad` and any other text are not.
  result = not hasStatusColumn or cell.len == 0 or cell == "1" or
    cmpIgnoreCase(cell, "good") == 0
