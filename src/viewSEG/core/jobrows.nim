## Rows of the job database: what a shot-log row's status cell means.
from std/strutils import cmpIgnoreCase

const
  ValidStatusWords* = ["1", "good"]
    ## Status texts that mark a shot valid (ASCII case-insensitive).
  NotValidStatusWords* = ["0", "void", "bad"]
    ## Status texts that mark a shot not valid (ASCII case-insensitive).
  UnknownStatusValid* = false
    ## Whether a status text found in neither list marks a shot valid.
  BlankStatusValid* = true
    ## Whether a blank status cell marks a shot valid.

func hasWord(words: openArray[string]; cell: string): bool =
  for w in words:
    if cmpIgnoreCase(w, cell) == 0:
      return true

func shotValid*(cell: string; hasStatusColumn: bool): bool =
  ## Whether a shot-log row is valid. `cell` is the row's status text, already
  ## stripped. With no status column (`hasStatusColumn` false) every row is
  ## valid. Otherwise a blank cell follows `BlankStatusValid`, a word of
  ## `ValidStatusWords` is valid, a word of `NotValidStatusWords` is not, and any
  ## other text follows `UnknownStatusValid`; words match ASCII case-insensitively.
  if not hasStatusColumn:
    result = true
  elif cell.len == 0:
    result = BlankStatusValid
  elif ValidStatusWords.hasWord(cell):
    result = true
  elif NotValidStatusWords.hasWord(cell):
    result = false
  else:
    result = UnknownStatusValid
